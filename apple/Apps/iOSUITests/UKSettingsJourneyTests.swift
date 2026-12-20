import UIKit
import XCTest

/// The Settings lane's pages in the UIKit port (`UIKit/Features/Settings`) and the SwiftUI
/// app's: the Settings page's switches and link rows, Licenses, the Privacy Policy sheet, the
/// First Run replay from Settings and the Notifications sheet, each with identifiers, labels,
/// roles and 44 pt targets, and the page at AX5 with a scoped accessibility audit. They run on
/// both apps (the SwiftUI app is the parity reference).
///
/// Run with `python3 tools/ios_sim.py uitest --app uikit --only UKSettingsJourneyTests --batch-size 3`.
/// Needs `tools/mock_service.py --port 8765`.
final class UKSettingsJourneyTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    @MainActor
    private func launch(
        _ env: [String: String] = [:], topic: String? = nil, largeText: Bool = false, arguments: [String] = []
    ) -> XCUIApplication {
        var environment = [
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_TAB": "settings",
        ]
        #if FST_UIKIT_PORT
        if let topic { environment["FST_DEBUG_ROUTE"] = "settingsTopic:\(topic)" }
        #endif
        environment.merge(env) { $1 }
        let app = FestivalApp.makeApp(environment)
        app.launchArguments += arguments
        if largeText {
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
            ]
        }
        app.launch()
        return app
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Opens App Settings explicitly so a restored root never hides the native slider.
    @MainActor
    private func openOpacitySettings(in app: XCUIApplication) -> XCUIElement {
        let slider = app.sliders["fst.settings.card-background-opacity"]
        if !slider.exists {
            let settings = app.buttons["Settings"].firstMatch
            if settings.waitForExistence(timeout: FestivalApp.budget(5)), settings.isHittable {
                settings.tap()
            }
            ShellUITestSupport.openSettingsTopic("appSettings", showing: slider, in: app)
        }
        return slider
    }

    /// Move to the middle or default, falling back to a native track drag when AX adjustment is imprecise.
    @MainActor
    private func setOpacity(_ slider: XCUIElement, position: Double, value: String) -> String {
        func matches(_ observed: String?) -> Bool {
            guard position == 0.5 else { return observed == value }
            guard let observed, observed.hasSuffix("%"), let percent = Int(observed.dropLast()) else { return false }
            return (40...60).contains(percent)
        }
        slider.adjust(toNormalizedSliderPosition: position)
        let deadline = Date().addingTimeInterval(FestivalApp.budget(1))
        var observed: String?
        while Date() < deadline {
            observed = slider.value as? String
            if matches(observed) { return observed ?? value }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        for _ in 0..<3 {
            let current = (observed?.hasSuffix("%") == true)
                ? Double(String(observed?.dropLast() ?? "")).map { $0 / 100 } : (observed == "Default" ? 0 : nil)
            let from = current.map { $0 <= 0.04 ? 0.04 : $0 } ?? (position == 0 ? 0.5 : 0.04)
            slider.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5)).press(
                forDuration: 0.05,
                thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: position == 0 ? -0.05 : position, dy: 0.5)),
                withVelocity: .slow, thenHoldForDuration: 0.15
            )
            observed = slider.value as? String
            if matches(observed) { return observed ?? value }
        }
        XCTAssertTrue(matches(observed), "Slider value is \(observed ?? "unavailable"), expected \(value)")
        return observed ?? value
    }

    /// Assert that the Settings page controls belong to the shared display edge.
    ///
    /// - Parameters:
    ///   - app: The running Settings app.
    ///   - edgeMinX: The leading edge of display-owned chrome.
    ///   - selectedAccount: Whether Notifications and a named Profile are expected.
    /// - Returns: Frames used to verify that navigation leaves the chrome unchanged.
    @MainActor
    private func assertDisplayEdgeChrome(
        in app: XCUIApplication,
        edgeMinX: CGFloat,
        selectedAccount: Bool
    ) -> [String: CGRect] {
        let profile = app.buttons.matching(identifier: "fst.shell.profile")
        XCTAssertTrue(profile.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(
            app.buttons.matching(identifier: "fst.quick-links.open").count, 0,
            "Settings must not expose Quick Links"
        )
        XCTAssertEqual(profile.count, 1, "the split keeps one window account group")
        XCTAssertTrue(profile.firstMatch.isHittable)
        XCTAssertGreaterThanOrEqual(
            profile.firstMatch.frame.minX, edgeMinX - 1,
            "Profile belongs to display-edge chrome"
        )

        var controls = [
            "profile": profile.firstMatch.frame,
        ]
        if selectedAccount {
            let notifications = app.buttons.matching(identifier: "fst.shell.notifications")
            XCTAssertTrue(notifications.firstMatch.waitForExistence(timeout: 10))
            XCTAssertEqual(notifications.count, 1, "the selected account keeps one Notifications button")
            XCTAssertEqual(profile.firstMatch.label, "Profile: Fixture Player 1")
            XCTAssertTrue(notifications.firstMatch.isHittable)
            XCTAssertGreaterThanOrEqual(
                notifications.firstMatch.frame.minX, edgeMinX - 1,
                "Notifications belongs to display-edge chrome"
            )
            controls["notifications"] = notifications.firstMatch.frame
        }
        return controls
    }

    /// Assert the wide Settings placeholder's accessibility content and rendered text.
    ///
    /// - Parameters:
    ///   - app: The running Settings app.
    ///   - window: The live app window.
    ///   - selectedAccount: Whether the selected-account controls are expected.
    /// - Returns: The rendered instruction's line height.
    @MainActor
    private func assertSettingsPlaceholder(
        in app: XCUIApplication,
        window: CGRect,
        selectedAccount: Bool
    ) throws -> CGFloat {
        let instruction = "Select a setting to see more options here"
        let placeholder = element(app, "fst.settings.placeholder")
        XCTAssertTrue(placeholder.waitForExistence(timeout: 15))
        _ = assertDisplayEdgeChrome(
            in: app, edgeMinX: window.midX, selectedAccount: selectedAccount
        )
        let labels = placeholder.staticTexts.allElementsBoundByIndex
        XCTAssertEqual(labels.map(\.label), ["Settings", instruction])
        XCTAssertTrue(placeholder.images.allElementsBoundByIndex.isEmpty)
        XCTAssertTrue(placeholder.buttons.allElementsBoundByIndex.isEmpty)
        XCTAssertFalse(app.buttons["fst.split.close"].exists)
        let heading = placeholder.staticTexts["Settings"]
        let subtitle = placeholder.staticTexts[instruction]
        XCTAssertTrue(heading.isHittable)
        XCTAssertTrue(subtitle.isHittable)
        XCTAssertLessThan(heading.frame.maxY, subtitle.frame.minY)
        let reading = RecognizedText.recognize(subtitle, label: instruction, frame: subtitle.frame)
        XCTAssertTrue(RecognizedText.showsWhole(instruction, in: reading.text))
        let inkHeight = try XCTUnwrap(RecognizedText.recognizeLine("Select", in: subtitle).lineHeight)
        let image = try XCTUnwrap(subtitle.screenshot().image.cgImage)
        let contrast = try SongsUITestSupport.measuredTextContrast(in: SongsUITestSupport.bitmapPixels(image))
        XCTAssertGreaterThan(contrast.brightPixels, 100, "The subtitle crop must contain text")
        XCTAssertGreaterThanOrEqual(contrast.ratio, 4.5, "The rendered subtitle must stay legible")
        return inkHeight
    }

    /// Exercise the existing default and AX5 placeholder assertions in one wide split.
    ///
    /// - Parameters:
    ///   - environment: Launch overrides for the Settings app.
    ///   - selectedAccount: Whether the selected-account controls are expected.
    ///   - recordingPrefix: Prefix for the standard screenshot attachments.
    ///   - window: Resolves the live window after each launch.
    ///   - capture: Optional physical-device capture after placeholder assertions.
    ///   - exercise: Optional routing check before each launch is terminated.
    @MainActor
    private func assertWideSettingsPlaceholderScalesAndReadsInOrder(
        environment: [String: String] = ["FST_UI_TEST_RESET_VISUALS": "1"],
        selectedAccount: Bool = false,
        recordingPrefix: String = "settings-split-placeholder",
        window: (XCUIApplication) throws -> CGRect,
        capture: ((XCUIApplication, String) -> Void)? = nil,
        exercise: ((XCUIApplication, CGRect, String) throws -> Void)? = nil
    ) throws {
        var defaultInkHeight: CGFloat = 0
        for largeText in [false, true] {
            let app = launch(environment, largeText: largeText)
            defer { app.terminate() }
            let frame = try window(app)
            let inkHeight = try assertSettingsPlaceholder(
                in: app, window: frame, selectedAccount: selectedAccount
            )
            if largeText {
                XCTAssertGreaterThan(inkHeight, defaultInkHeight * RecognizedText.minimumGrowth)
            } else {
                defaultInkHeight = inkHeight
            }
            let phase = largeText ? "ax5" : "large"
            SongsUITestSupport.record(app, name: "\(recordingPrefix)-\(phase)")
            capture?(app, phase)
            try exercise?(app, frame, phase)
        }
    }

    /// Whether two accessibility frames are unchanged within point tolerance.
    ///
    /// - Parameters:
    ///   - lhs: The first frame.
    ///   - rhs: The second frame.
    /// - Returns: `true` when every edge agrees within one point.
    private static func sameFrame(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) < 1
            && abs(lhs.minY - rhs.minY) < 1
            && abs(lhs.width - rhs.width) < 1
            && abs(lhs.height - rhs.height) < 1
    }

    // MARK: - Settings page

    #if FST_UIKIT_PORT
    /// Card opacity previews and persists as a named native slider at Large and AX5.
    @MainActor
    func testCardBackgroundOpacityPersistsAndPassesScopedAccessibilityAudit() throws {
        let environment = [
            "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off", "FST_DEBUG_FLAT_BACKDROP": "1",
            "FST_UI_TEST_RESET_VISUALS": "1",
        ]
        for large in [false, true] {
            let app = launch(environment, topic: "appSettings", largeText: large)
            let slider = openOpacitySettings(in: app)
            XCTAssertTrue(slider.waitForExistence(timeout: FestivalApp.budget(15)), app.debugDescription)
            if !slider.isHittable { SongsUITestSupport.reveal(slider, in: app, scrollingUp: true) }
            positionWrappedSetting(slider, in: app)
            if !slider.isHittable { SongsUITestSupport.reveal(slider, in: app, scrollingUp: true) }
            XCTAssertEqual(slider.label, "Card Background Opacity")
            XCTAssertEqual(slider.value as? String, "Default")
            XCTAssertGreaterThanOrEqual(slider.frame.height, 43.5)
            XCTAssertGreaterThanOrEqual(slider.frame.width, 200, "AX5 \(large), crushed slider frame \(slider.frame)")
            XCTAssertTrue(slider.isEnabled, "AX5 \(large), value \(slider.value as? String ?? "unavailable")")
            XCTAssertTrue(slider.isHittable, "AX5 \(large), frame \(slider.frame)")
            let title = app.staticTexts["Card Background Opacity"]
            XCTAssertTrue(title.exists)
            let subtitle = app.staticTexts["Adjusts card transparency over artwork."]
            XCTAssertTrue(subtitle.exists)
            if large {
                let window = app.windows.firstMatch.frame
                XCTAssertGreaterThanOrEqual(title.frame.minX, window.minX)
                XCTAssertLessThanOrEqual(title.frame.maxX, window.maxX)
                XCTAssertGreaterThanOrEqual(slider.frame.minX, window.minX)
                XCTAssertLessThanOrEqual(slider.frame.maxX, window.maxX)
            }
            let chosen = setOpacity(slider, position: 0.5, value: "40%–60%")
            SongsUITestSupport.record(app, name: "settings-card-opacity-\(large ? "ax5" : "large")")
            var issues: [String] = []
            try app.performAccessibilityAudit(for: [.elementDetection, .sufficientElementDescription, .hitRegion]) { issue in
                guard issue.element?.identifier == slider.identifier else { return true }
                issues.append(issue.compactDescription)
                return true
            }
            XCTAssertEqual(issues, [])
            app.terminate()

            let reopened = launch(
                ["FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off"],
                topic: "appSettings", largeText: large
            )
            let persisted = openOpacitySettings(in: reopened)
            XCTAssertTrue(persisted.waitForExistence(timeout: FestivalApp.budget(15)))
            XCTAssertEqual(persisted.value as? String, chosen)
            if !persisted.isHittable { SongsUITestSupport.reveal(persisted, in: reopened, scrollingUp: true) }
            _ = setOpacity(persisted, position: 0, value: "Default")
            reopened.terminate()
        }
    }

    /// Reduce Transparency owns the slider, including its disabled and spoken state.
    @MainActor
    func testCardBackgroundOpacityIsDisabledByReduceTransparency() throws {
        let app = launch([
            "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off",
            "FST_UI_TEST_RESET_VISUALS": "1",
        ], topic: "appSettings", arguments: ["-fst.settings.cardBackgroundOpacity", "0.5"])
        defer { app.terminate() }
        XCTAssertTrue(openOpacitySettings(in: app).waitForExistence(timeout: FestivalApp.budget(15)))
        ShellUITestSupport.leaveSettingsTopic(in: app)
        let toggle = app.switches["fst.settings.less-transparency"]
        ShellUITestSupport.openSettingsTopic("accessibility", showing: toggle, in: app)
        SongsUITestSupport.setSwitch(toggle, to: "1")
        ShellUITestSupport.leaveSettingsTopic(in: app)
        let slider = openOpacitySettings(in: app)
        XCTAssertTrue(slider.waitForExistence(timeout: FestivalApp.budget(15)), app.debugDescription)
        positionWrappedSetting(slider, in: app)
        let disabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == false"), object: slider)
        XCTAssertEqual(XCTWaiter.wait(for: [disabled], timeout: FestivalApp.budget(5)), .completed,
                       "Slider is \(slider.isEnabled ? "enabled" : "disabled"), value \(slider.value as? String ?? "unavailable")")
        XCTAssertEqual(slider.label, "Card Background Opacity")
        XCTAssertEqual(slider.value as? String, "Opaque, managed by accessibility settings")
        XCTAssertTrue(app.staticTexts[
            "Locked to opaque while Reduce Transparency or Increase Contrast is on."
        ].exists)
        XCTAssertGreaterThanOrEqual(slider.frame.height, 43.5)
        SongsUITestSupport.record(app, name: "settings-card-opacity-accessibility")
    }

    /// Opening a split topic changes its accessibility state, not its rendered row.
    @MainActor
    func testSplitSettingsSelectionHasNoVisibleMarker() throws {
        func assertUnchanged(_ before: ButtonFillPixels, _ after: ButtonFillPixels, topic: String) {
            XCTAssertEqual(after.width, before.width)
            XCTAssertEqual(after.height, before.height)
            XCTAssertEqual(after.pixels.count, before.pixels.count)
            guard after.pixels.count == before.pixels.count else { return }
            let changed = stride(from: 0, to: before.pixels.count, by: 4).filter { offset in
                (0..<3).contains { channel in
                    abs(Int(before.pixels[offset + channel]) - Int(after.pixels[offset + channel])) > 12
                }
            }.count
            XCTAssertLessThan(Double(changed) / Double(before.width * before.height), 0.05,
                              "\(topic) visibly changed after selection")
        }

        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { if isPad { XCUIDevice.shared.orientation = .portrait } }
        let app = launch(["FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off"])
        defer { app.terminate() }
        let environment = ProcessInfo.processInfo.environment
        if environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo") {
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
                abs(app.windows.firstMatch.frame.width - 951) < 1
            }, "Requires unfolded Duo")
        }
        let placeholder = element(app, "fst.settings.placeholder")
        try XCTSkipUnless(placeholder.waitForExistence(timeout: 15), "Requires a real wide Settings split")
        SongsUITestSupport.record(app, name: "settings-split-root")
        let row = app.buttons["fst.settings.topic.appSettings"]
        XCTAssertTrue(row.waitForExistence(timeout: 10) && row.isHittable)
        XCTAssertFalse(row.isSelected)
        let beforeFrame = row.frame
        let beforeImage = try XCTUnwrap(row.screenshot().image.cgImage)
        let before = try XCTUnwrap(ButtonFillPixels(image: beforeImage, pointWidth: beforeFrame.width))

        row.tap()
        let toggle = app.switches["fst.settings.show-instrument-icons"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        let selected = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND isSelected == true", "fst.settings.topic."
        ))
        XCTAssertEqual(selected.count, 1)
        XCTAssertTrue(row.isSelected)
        XCTAssertEqual(row.label, "App Settings")
        XCTAssertEqual(row.elementType, .button)
        XCTAssertEqual(row.frame.minX, beforeFrame.minX, accuracy: 1)
        XCTAssertEqual(row.frame.minY, beforeFrame.minY, accuracy: 1)
        XCTAssertEqual(row.frame.width, beforeFrame.width, accuracy: 1)
        XCTAssertEqual(row.frame.height, beforeFrame.height, accuracy: 1)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let afterImage = try XCTUnwrap(row.screenshot().image.cgImage)
        let after = try XCTUnwrap(ButtonFillPixels(image: afterImage, pointWidth: row.frame.width))
        assertUnchanged(before, after, topic: "App Settings")
        SongsUITestSupport.record(app, name: "settings-split-selected-no-marker")

        let next = app.buttons["fst.settings.topic.scoreAndPath"]
        XCTAssertTrue(next.isHittable)
        let nextImage = try XCTUnwrap(next.screenshot().image.cgImage)
        let nextBefore = try XCTUnwrap(ButtonFillPixels(image: nextImage, pointWidth: next.frame.width))
        next.tap()
        XCTAssertTrue(next.isSelected)
        XCTAssertFalse(row.isSelected)
        XCTAssertEqual(selected.count, 1, "Only the newly opened topic is selected")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let nextSelectedImage = try XCTUnwrap(next.screenshot().image.cgImage)
        let nextAfter = try XCTUnwrap(ButtonFillPixels(image: nextSelectedImage, pointWidth: next.frame.width))
        assertUnchanged(nextBefore, nextAfter, topic: "Score and Path")
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// Exercise the same selection and pixel assertions on the actual unfolded Duo.
    @MainActor
    func testPhysicalUnfoldedSettingsSelectionHasNoVisibleMarker() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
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
        try testSplitSettingsSelectionHasNoVisibleMarker()
    }
    #endif

    /// A fitting App Settings page returns to the same position after a drag.
    @MainActor
    func testFittingAppSettingsDoesNotScroll() throws {
        let app = launch(["FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off"], topic: "appSettings")
        defer { app.terminate() }
        let first = app.switches["fst.settings.show-instrument-icons"]
        let last = app.buttons["fst.settings.feedback.feature"]
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        XCTAssertTrue(last.waitForExistence(timeout: 10))
        let scroll = app.scrollViews.containing(.switch, identifier: first.identifier).firstMatch
        XCTAssertTrue(scroll.exists)
        XCTAssertTrue(scroll.frame.contains(first.frame) && scroll.frame.contains(last.frame),
                      "This check needs the whole App Settings content to fit")
        let before = first.frame
        scroll.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(first.frame.minY, before.minY, accuracy: 1, "Fitting content changed its resting position")
        SongsUITestSupport.record(app, name: "settings-fitting-after-drag")
    }

    /// The iPad's native Quick Links item responds throughout a 44 pt hit region.
    @MainActor
    func testIPadQuickLinksHitRegion() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires iPad")
        let app = launch([
            "FST_DEBUG_TAB": "leaderboards",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_WHATS_NEW": "off",
        ])
        defer { app.terminate() }
        let open = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 15) && open.isHittable)
        for offset in [
            CGVector(dx: -21.5, dy: 0), CGVector(dx: 21.5, dy: 0),
            CGVector(dx: 0, dy: -21.5), CGVector(dx: 0, dy: 21.5),
        ] {
            let frame = open.frame
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX + offset.dx, dy: frame.midY + offset.dy)).tap()
            let row = FestivalApp.quickLinkRow("instrument:Solo_Guitar", label: "Lead", in: app)
            XCTAssertTrue(row.waitForExistence(timeout: 10), "Quick Links ignored offset \(offset) from \(frame)")
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
            XCTAssertTrue(row.waitForNonExistence(timeout: 10))
        }
    }

    #if FST_UIKIT_PORT
    /// Rotating a split Settings page keeps every link description fully painted.
    @MainActor
    func testIPadSettingsLinkDescriptionsWrapAfterRotation() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires iPad")
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original }
        device.orientation = .landscapeLeft
        let app = launch(["FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off"])
        defer { app.terminate() }
        WindowResize.fill(app)
        let row = app.buttons["fst.settings.topic.appSettings"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()
        XCTAssertTrue(app.switches["fst.settings.show-instrument-icons"].waitForExistence(timeout: 10))

        let description = "General Festival Score Tracker app settings."
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            device.orientation = orientation
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) {
                let frame = app.windows.firstMatch.frame
                return orientation == .portrait ? frame.height > frame.width : frame.width > frame.height
            }, "The iPad did not rotate to \(orientation)")
            if orientation == .portrait {
                // Portrait pushes the topic instead of showing the split list.
                let back = ShellUITestSupport.backButton(in: app)
                XCTAssertTrue(back.waitForExistence(timeout: 10))
                back.tap()
            }
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) {
                row.exists && row.isHittable
            }, "The Settings list did not settle after \(orientation)")
            if orientation == .landscapeLeft {
                row.tap()
                XCTAssertTrue(app.switches["fst.settings.show-instrument-icons"].waitForExistence(timeout: 10))
                XCTAssertTrue(row.isHittable, "The Settings list is not visible beside its topic")
            }
            XCTAssertGreaterThanOrEqual(row.frame.height, 44)
            let reading = RecognizedText.recognize(row, label: description, frame: row.frame)
            XCTAssertTrue(
                RecognizedText.showsWhole(description, in: reading.text),
                "\(orientation): \(reading.text ?? "No rendered description")"
            )
            if orientation == .landscapeLeft {
                let longRow = app.buttons["fst.settings.topic.serviceInfo"]
                let longDescription = "Live leaderboard update status, exact phase progress when available, and publication timing."
                XCTAssertTrue(longRow.waitForExistence(timeout: 10))
                let list = app.scrollViews.containing(.button, identifier: longRow.identifier).firstMatch
                XCTAssertTrue(list.exists)
                for _ in 0..<6 {
                    if longRow.isHittable, list.frame.contains(longRow.frame),
                       SongsUITestSupport.clearsBottomChrome(longRow, in: app) { break }
                    list.swipeUp()
                }
                XCTAssertTrue(longRow.isHittable)
                let capture = longRow.screenshot()
                let attachment = XCTAttachment(screenshot: capture)
                attachment.name = "settings-ipad-long-description"
                attachment.lifetime = .keepAlways
                add(attachment)
                let readings = [
                    RecognizedText.lines(in: capture, orientation: .right),
                    RecognizedText.lines(in: capture, orientation: .left),
                    RecognizedText.lines(in: capture),
                ]
                let lines = readings.first {
                    RecognizedText.showsWhole(longDescription, in: $0.map(\.text).joined(separator: " "))
                } ?? readings[0]
                XCTAssertTrue(
                    RecognizedText.showsWhole(longDescription, in: lines.map(\.text).joined(separator: " ")),
                    "Description is not wholly painted: \(lines)"
                )
                XCTAssertGreaterThanOrEqual(lines.count, 3, "The split-list description did not wrap: \(lines)")
            }
        }
        SongsUITestSupport.record(app, name: "settings-ipad-link-description-rotated")
    }
    #endif

    /// Largest text overflows a phone's App Settings and remains reachable by scrolling.
    @MainActor
    func testAppSettingsScrollsAtLargestTextOnPhone() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Requires a phone-sized window")
        let app = launch(["FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off"],
                         topic: "appSettings", largeText: true)
        defer { app.terminate() }
        let first = app.switches["fst.settings.show-instrument-icons"]
        let last = app.switches["fst.settings.enable-visual-order"]
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        let scroll = app.scrollViews.containing(.switch, identifier: first.identifier).firstMatch
        XCTAssertTrue(scroll.exists)
        let before = first.frame.minY
        scroll.swipeUp()
        XCTAssertLessThan(first.frame.minY, before - 10, "Overflowing content did not move")
        XCTAssertTrue(last.waitForExistence(timeout: 10))
        SongsUITestSupport.reveal(last, in: app, scrollingUp: true)
        XCTAssertTrue(last.isHittable)
        SongsUITestSupport.record(app, name: "settings-overflow-ax5")
    }

    /// Settings offers no Quick Links; described topic rows drill down natively, and compact
    /// Back and split Back both return to the same list position, preserving the setting.
    @MainActor
    func testSettingsTopicDrillDownAndBackPreservesScrollPosition() throws {
        let app = launch(["FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off"], largeText: true)
        defer { app.terminate() }
        let firstTopic = app.buttons["fst.settings.topic.appSettings"]
        XCTAssertTrue(firstTopic.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertFalse(app.buttons["fst.quick-links.open"].exists, "Settings must not offer Quick Links")
        let split = element(app, "fst.settings.placeholder").exists
        let row = app.buttons["fst.settings.topic.leaderboard"]
        SongsUITestSupport.reveal(row, in: app, scrollingUp: true)
        XCTAssertTrue(row.isHittable)
        XCTAssertEqual(row.label, "Leaderboard")
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        let painted = RecognizedText.lines(in: row.screenshot()).map(\.text).joined(separator: " ")
        XCTAssertTrue(RecognizedText.showsWhole("Ranking options", in: painted), "Topic description: \(painted)")
        let toggle = app.switches["fst.settings.experimental-ranks"]
        XCTAssertFalse(toggle.exists, "Topic controls live in their sub-page")
        XCTAssertFalse(row.isSelected)
        let frame = row.frame
        row.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: FestivalApp.budget(10)))
        if split { XCTAssertTrue(row.isSelected) }
        let original = try XCTUnwrap(toggle.value as? String)
        let changed = original == "1" ? "0" : "1"
        SongsUITestSupport.setSwitch(toggle, to: changed)
        ShellUITestSupport.leaveSettingsTopic(in: app)
        XCTAssertTrue(row.isHittable)
        XCTAssertFalse(row.isSelected)
        XCTAssertEqual(row.frame.minY, frame.minY, accuracy: 1)
        row.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertEqual(toggle.value as? String, changed)
        SongsUITestSupport.setSwitch(toggle, to: original)
    }
    #endif

    /// The first switch remains a named, operable target below the native header.
    @MainActor
    func testNativeSettingsHeaderKeepsFirstSwitchReachable() throws {
        let app = launch([
            "FST_DEBUG_FLAT_BACKDROP": "1", "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
        ], topic: "appSettings")
        defer { app.terminate() }
        let window = app.windows.firstMatch.frame
        try XCTSkipUnless(window.width < 500 && window.height > window.width, "Requires a phone or the Duo cover")
        let toggle = app.switches["fst.settings.show-instrument-icons"]
        XCTAssertTrue(toggle.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertTrue(toggle.isHittable && toggle.isEnabled)
        XCTAssertTrue(toggle.label.hasPrefix("Show Instrument Icons"))
        XCTAssertGreaterThanOrEqual(toggle.frame.height, 44)
        XCTAssertEqual(toggle.value as? String, "1")
        SongsUITestSupport.record(app, name: "settings-native-header")

        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "1")
    }

    /// Adding the available Feedback actions leaves the open preferences' state in place.
    @MainActor
    func testFeedbackAvailabilityPreservesOpenPathChoice() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["FST_SETTINGS_FEEDBACK_TEST"] == "1",
            "Requires the dedicated Feedback availability fixture"
        )
        let origin = try XCTUnwrap(URL(string: SongsUITestSupport.fixtureURL))
        try XCTSkipUnless(origin.scheme == "http" && origin.host == "127.0.0.1" && origin.port != nil)

        struct Capability: Decodable {
            let features: String
            let lastFeatures: Bool?
        }
        func fixture(_ query: String = "") async throws -> Capability {
            let url = try XCTUnwrap(URL(string: "/__feedback__/mode\(query)", relativeTo: origin))
            let (data, response) = try await URLSession.shared.data(from: url)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            return try JSONDecoder().decode(Capability.self, from: data)
        }

        let off = try await fixture("?features=off&reset=1")
        XCTAssertEqual(off.features, "off")
        let app = launch([
            "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
        ], topic: "appSettings", arguments: [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.accessibility.reduceMotion", "YES",
            "-fst.settings.pathDefaultView", "image",
        ])
        defer { app.terminate() }
        #if FST_UIKIT_PORT
        let order = app.switches["fst.settings.enable-visual-order"]
        XCTAssertTrue(order.waitForExistence(timeout: FestivalApp.budget(10)))
        let original = try XCTUnwrap(order.value as? String)
        SongsUITestSupport.setSwitch(order, to: "1")
        let score = element(app, "fst.settings.song-row-order.score")
        XCTAssertTrue(score.waitForExistence(timeout: FestivalApp.budget(5)))
        let position = score.value as? String
        #else
        let choiceID = "fst.settings.path-default-view"
        let choice = element(app, choiceID)
        let image = app.buttons["\(choiceID).image"]
        XCTAssertTrue(FeedbackJourney.scrollTo(choice, in: app))
        choice.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)).tap()
        XCTAssertTrue(image.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertTrue(image.isSelected)
        #endif
        let report = FeedbackJourney.row("bug", in: app)
        XCTAssertFalse(report.exists)
        let read = try await fixture()
        XCTAssertEqual(read.lastFeatures, false)

        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: FestivalApp.budget(10)))
        let on = try await fixture("?features=on&reset=1")
        XCTAssertEqual(on.features, "on")
        SongsUITestSupport.rootControl("Settings", app: app).tap()
        #if FST_UIKIT_PORT
        ShellUITestSupport.openSettingsTopic("appSettings", showing: order, in: app)
        #endif
        XCTAssertTrue(report.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(FeedbackJourney.row("feature", in: app).exists)
        #if FST_UIKIT_PORT
        XCTAssertEqual(order.value as? String, "1")
        XCTAssertEqual(score.value as? String, position)
        SongsUITestSupport.setSwitch(order, to: original)
        #else
        XCTAssertEqual(choice.value as? String, "Image, Expanded")
        XCTAssertTrue(image.exists && image.isSelected)
        XCTAssertTrue(FeedbackJourney.scrollTo(image, in: app))
        SongsUITestSupport.record(app, name: "settings-chopt-choice-after-feedback-available")
        #endif
    }

    /// Settings separators align with the switch labels, including the row revealed by a switch.
    @MainActor
    func testSettingsSeparatorsStartAtRowContent() throws {
        let app = launch([
            "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off", "FST_DEBUG_FLAT_BACKDROP": "1",
        ], arguments: [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.accessibility.reduceMotion", "YES",
        ])
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let bounds = window.frame
        try XCTSkipUnless(bounds.width < 500 && bounds.height > bounds.width, "Requires a phone or the Duo cover")

        let icons = app.switches["fst.settings.show-instrument-icons"]
        ShellUITestSupport.openSettingsTopic("appSettings", showing: icons, in: app)
        XCTAssertTrue(icons.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertTrue(icons.isHittable && icons.isEnabled)
        try assertInsetSeparator(after: icons, in: window)
        SongsUITestSupport.record(app, name: "settings-separator-at-top")

        let filter = app.switches["fst.settings.filter-invalid-scores"]
        ShellUITestSupport.leaveSettingsTopic(in: app)
        ShellUITestSupport.openSettingsTopic("scoreAndPath", showing: filter, in: app)
        let leeway = app.sliders["fst.settings.leeway"]
        XCTAssertTrue(filter.exists)
        positionWrappedSetting(filter, in: app)
        XCTAssertTrue(filter.isHittable && filter.isEnabled)
        XCTAssertTrue(filter.label.hasPrefix("Filter Invalid Scores"))
        XCTAssertGreaterThanOrEqual(filter.frame.height, 44)
        let original = try XCTUnwrap(filter.value as? String)
        defer { SongsUITestSupport.setSwitch(filter, to: original) }
        SongsUITestSupport.setSwitch(filter, to: "0")
        XCTAssertTrue(leeway.waitForNonExistence(timeout: FestivalApp.budget(5)))
        SongsUITestSupport.setSwitch(filter, to: "1")
        XCTAssertTrue(leeway.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertEqual(leeway.label, "Max Score Leeway")
        XCTAssertGreaterThan(leeway.frame.minY, filter.frame.maxY)
        try assertInsetSeparator(after: filter, in: window)
        SongsUITestSupport.record(app, name: "settings-separator-with-leeway")
    }

    /// A one-point band must be visible after the padding but absent in the leading gutter.
    @MainActor
    private func assertInsetSeparator(after row: XCUIElement, in window: XCUIElement) throws {
        let frame = row.frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
        let image = try XCTUnwrap(window.screenshot().image.cgImage)
        let scale = CGFloat(image.width) / window.frame.width
        let first = Int((frame.maxY + 4) * scale)
        let last = Int((frame.maxY + 9) * scale)
        XCTAssertGreaterThan(first, 1)
        XCTAssertLessThan(last + 1, image.height)
        let pixels = try SongsUITestSupport.bitmapPixels(image)
        func brightness(at y: Int, offsets: ClosedRange<CGFloat>) -> Double {
            let columns = Int((frame.minX + offsets.lowerBound) * scale)...Int((frame.minX + offsets.upperBound) * scale)
            return Double(columns.reduce(0) { $0 + Int(pixels[(y * image.width + $1) * 4]) }) / Double(columns.count)
        }
        let baseline = first - 2
        let content: ClosedRange<CGFloat> = 6...44
        let gutter: ClosedRange<CGFloat> = -10 ... -5
        let line = try XCTUnwrap((first...last).max { brightness(at: $0, offsets: content) < brightness(at: $1, offsets: content) })
        let contentRise = brightness(at: line, offsets: content) - brightness(at: baseline, offsets: content)
        let gutterRise = brightness(at: line, offsets: gutter) - brightness(at: baseline, offsets: gutter)
        XCTAssertGreaterThan(contentRise, 8, "The separator must be painted under \(row.identifier)")
        XCTAssertLessThan(gutterRise, contentRise / 3, "The separator must not cross the leading gutter")
    }

    // These journeys move the persisted slider. Restore the fixture's preference file after
    // a run on a reused simulator, rather than approximating the original value with a gesture.

    /// Leeway's native slider updates the signed value, example cap and wrapped explanation together.
    @MainActor
    func testLeewayShowsBoundsAndReadableExample() throws {
        let app = launch([
            "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off", "FST_DEBUG_FLAT_BACKDROP": "1",
            "FST_UI_TEST_CLEAR_PROFILE": "0", "FST_DEBUG_ANONYMOUS": "1",
        ], topic: "scoreAndPath", arguments: [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.accessibility.reduceMotion", "YES", "-fst.accessibility.moreContrast", "NO",
        ])
        defer { app.terminate() }
        let window = app.windows.firstMatch.frame
        try XCTSkipUnless(window.width < 500 && window.height > window.width, "Requires a phone or the Duo cover")
        let filter = app.switches["fst.settings.filter-invalid-scores"]
        XCTAssertTrue(filter.waitForExistence(timeout: FestivalApp.budget(15)))
        positionWrappedSetting(filter, in: app)
        let originalState = try XCTUnwrap(filter.value as? String)
        defer { SongsUITestSupport.setSwitch(filter, to: originalState) }
        SongsUITestSupport.setSwitch(filter, to: "1")
        let slider = app.sliders["fst.settings.leeway"]
        XCTAssertTrue(slider.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertEqual(slider.label, "Max Score Leeway")
        XCTAssertTrue(slider.isHittable && slider.isEnabled)
        for (position, value, cap) in [(0.0, "-5.0%", "95,000"), (1.0, "+5.0%", "105,000")] {
            setLeewayEndpoint(slider, maximum: position == 1)
            let title = app.staticTexts["Maximum Score Leeway: \(value)"]
            let example = app.staticTexts.containing(
                NSPredicate(format: "label CONTAINS %@", "scores up to \(cap) as valid")
            ).firstMatch
            XCTAssertTrue(example.exists && title.exists)
            XCTAssertLessThan(filter.frame.maxY, title.frame.minY)
            XCTAssertLessThanOrEqual(title.frame.maxY, example.frame.minY)
            XCTAssertLessThanOrEqual(example.frame.maxY, slider.frame.minY)
            let shot = example.screenshot()
            let lines = RecognizedText.lines(in: shot)
            XCTAssertTrue(RecognizedText.showsWhole("scores up to \(cap) as valid",
                                                   in: lines.map(\.text).joined(separator: " ")))
            let inkBottom = try assertLeewayExampleLinePitch(in: shot, pointWidth: example.frame.width)
            if position == 1 {
                let trackTop = try leewayTrackTop(slider, increasedContrast: false)
                let gap = trackTop - example.frame.minY - inkBottom
                let geometry = XCTAttachment(string: "trackGap=\(gap); sliderHeight=\(slider.frame.height)")
                geometry.name = "settings-leeway-track-geometry"
                geometry.lifetime = .keepAlways
                add(geometry)
                if #available(iOS 27.3, *) {
                    XCTAssertEqual(gap, 20, accuracy: 2,
                                   "The active track should sit close below the painted example")
                }
            }
            SongsUITestSupport.record(app, name: "settings-leeway-\(position == 0 ? "minimum" : "maximum")")
        }
    }

    /// Settings changes the selected player's effective score and the signed full-chart request.
    @MainActor
    func testLeewayChangesSelectedScoreAndLeaderboardQuery() async throws {
        let app = launch([
            "FST_DEBUG_TAB": "songs", "FST_DEBUG_PROFILE": "fixture-leeway:Fixture Leeway",
            "FST_UI_TEST_CLEAR_PROFILE": "0", "FST_DEBUG_FLAT_BACKDROP": "1",
            "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off",
        ], arguments: [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.accessibility.reduceMotion", "YES", "-fst.settings.hideShop", "YES",
            "-fst.settings.showInstrumentIcons", "NO",
            "-fst.settings.metadataScore", "YES", "-fst.settings.metadataPercentage", "YES",
            "-fst.songs.sortMode", "title", "-fst.songs.sortAscending", "YES",
        ])
        defer { app.terminate() }
        let window = app.windows.firstMatch.frame
        try XCTSkipUnless(window.width < 500 && window.height > window.width, "Requires a phone or the Duo cover")
        let filter = app.switches["fst.settings.filter-invalid-scores"]
        let slider = app.sliders["fst.settings.leeway"]
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        let score = SongsUITestSupport.metadataElement("score", in: app)
        let accuracy = SongsUITestSupport.metadataElement("accuracy", in: app)
        let indicator = app.buttons["fst.songs.invalid-score.fixture-pulse"]
        let full = app.buttons["fst.song-detail.leaderboard.Solo_Guitar"]
        let first = element(app, "fst.song-leaderboard.row.fixture-player-1")

        func verifySongs(fallback: Bool, phase: String) {
            let expected = fallback ? "Score 94,000" : "Score 104,000"
            let expectedAccuracy = fallback ? "Full combo, accuracy 97 percent" : "Accuracy 99 percent"
            XCTAssertTrue(score.wait(for: \.label, toEqual: expected, timeout: FestivalApp.budget(15)))
            XCTAssertEqual(accuracy.label, expectedAccuracy)
            XCTAssertTrue(song.isHittable && song.label.contains(expected) && song.label.contains(expectedAccuracy))
            if fallback {
                XCTAssertTrue(indicator.waitForExistence(timeout: FestivalApp.budget(5)))
                XCTAssertEqual(indicator.label, "Invalid score indicator")
                XCTAssertTrue(indicator.isHittable)
                XCTAssertGreaterThanOrEqual(min(indicator.frame.width, indicator.frame.height), 43.5)
            } else {
                XCTAssertFalse(indicator.exists)
            }
            SongsUITestSupport.record(app, name: "settings-leeway-songs-\(phase)")
        }

        func tapBack() {
            let back = app.buttons["BackButton"]
            (back.exists && back.isHittable ? back : app.navigationBars.buttons.firstMatch).tap()
        }

        func verifyBoard(leeway: Double, phase: String) async throws {
            song.tap()
            XCTAssertTrue(full.waitForExistence(timeout: FestivalApp.budget(15)))
            SongsUITestSupport.reveal(full, in: app, scrollingUp: false)
            full.tap()
            XCTAssertTrue(first.waitForExistence(timeout: FestivalApp.budget(15)))
            let query = try await SongsUITestSupport.latestFixtureScoreQuery(fullOnly: true)
            XCTAssertEqual(query.top, 25)
            XCTAssertEqual(query.offset, 0)
            XCTAssertEqual(query.leeway, leeway)
            SongsUITestSupport.record(app, name: "settings-leeway-full-chart-\(phase)")
            tapBack()
            XCTAssertTrue(full.waitForExistence(timeout: FestivalApp.budget(10)))
            tapBack()
            XCTAssertTrue(song.waitForExistence(timeout: FestivalApp.budget(10)))
        }

        XCTAssertTrue(song.waitForExistence(timeout: FestivalApp.budget(15)))
        navigateViaDrawer("settings", to: filter, in: app, topic: "scoreAndPath")
        positionWrappedSetting(filter, in: app)
        SongsUITestSupport.setSwitch(filter, to: "1")
        XCTAssertTrue(slider.waitForExistence(timeout: FestivalApp.budget(5)))
        setLeewayEndpoint(slider, maximum: true)
        navigateViaDrawer("songs", to: song, in: app)
        verifySongs(fallback: false, phase: "maximum")
        try await verifyBoard(leeway: 5, phase: "maximum")

        navigateViaDrawer("settings", to: filter, in: app, topic: "scoreAndPath")
        positionWrappedSetting(filter, in: app)
        setLeewayEndpoint(slider, maximum: false)
        navigateViaDrawer("songs", to: song, in: app)
        verifySongs(fallback: true, phase: "minimum")
        try await verifyBoard(leeway: -5, phase: "minimum")

        navigateViaDrawer("settings", to: filter, in: app, topic: "scoreAndPath")
        positionWrappedSetting(filter, in: app)
        SongsUITestSupport.setSwitch(filter, to: "0")
        navigateViaDrawer("songs", to: song, in: app)
        verifySongs(fallback: false, phase: "switched-off")
    }

    /// Move the native slider to the exact endpoint, including the Duo cover's final step.
    @MainActor
    private func setLeewayEndpoint(_ slider: XCUIElement, maximum: Bool) {
        let value = maximum ? "+5.0%" : "-5.0%"
        slider.adjust(toNormalizedSliderPosition: maximum ? 1 : 0)
        if slider.value as? String != value {
            let nearEnd = slider.coordinate(withNormalizedOffset: CGVector(dx: maximum ? 0.94 : 0.06, dy: 0.5))
            nearEnd.press(forDuration: 0.05, thenDragTo: slider.coordinate(
                withNormalizedOffset: CGVector(dx: maximum ? 0.995 : 0.005, dy: 0.5)
            ), withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        XCTAssertEqual(slider.value as? String, value)
    }

    /// Higher contrast changes the slider's track paint without changing its accessible value.
    @MainActor
    func testLeewayTrackUsesIncreasedContrastTint() throws {
        let app = launch([
            "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off", "FST_DEBUG_FLAT_BACKDROP": "1",
            "FST_UI_TEST_CLEAR_PROFILE": "0", "FST_DEBUG_ANONYMOUS": "1",
        ], topic: "scoreAndPath", arguments: [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.accessibility.reduceMotion", "YES", "-fst.accessibility.moreContrast", "YES",
            "-fst.settings.filterInvalidScores", "YES",
        ])
        defer { app.terminate() }
        let window = app.windows.firstMatch.frame
        try XCTSkipUnless(window.width < 500 && window.height > window.width, "Requires a phone or the Duo cover")
        let slider = app.sliders["fst.settings.leeway"]
        XCTAssertTrue(slider.waitForExistence(timeout: FestivalApp.budget(15)))
        positionWrappedSetting(slider, in: app)
        XCTAssertTrue(slider.isHittable && slider.isEnabled)
        XCTAssertEqual(slider.label, "Max Score Leeway")
        setLeewayEndpoint(slider, maximum: true)
        _ = try leewayTrackTop(slider, increasedContrast: true)
        SongsUITestSupport.record(app, name: "settings-leeway-increased-contrast")
    }

    /// Find the first painted track line, keeping the thumb and track ends out of the sample.
    @MainActor
    private func leewayTrackTop(_ slider: XCUIElement, increasedContrast: Bool) throws -> CGFloat {
        let image = try XCTUnwrap(slider.screenshot().image.cgImage)
        let bytes = try SongsUITestSupport.bitmapPixels(image)
        let columns = image.width / 4 ..< image.width * 3 / 4
        let expected = increasedContrast ? [255, 255, 255] : [45, 130, 230]
        for y in 0..<image.height {
            var run = 0
            for x in columns {
                let offset = 4 * (y * image.width + x)
                let matches = expected.enumerated().allSatisfy { channel, value in
                    abs(Int(bytes[offset + channel]) - value) <= 8
                }
                run = matches ? run + 1 : 0
                if Double(run) > Double(columns.count) * 0.9 {
                    return slider.frame.minY + CGFloat(y) * slider.frame.width / CGFloat(image.width)
                }
            }
        }
        return try XCTUnwrap(nil, "No continuous \(increasedContrast ? "high-contrast white" : "brand-blue") track")
    }

    /// Switch between the mounted Settings and Songs destinations through their common drawer.
    @MainActor
    private func navigateViaDrawer(
        _ destination: String, to target: XCUIElement, in app: XCUIApplication, topic: String? = nil
    ) {
        ShellUITestSupport.tapToolbarItem(
            "fst.shell.drawer.open", overflowLabels: ["Menu", "Open Navigation"], in: app
        )
        let link = app.buttons["fst.shell.drawer.\(destination)"]
        XCTAssertTrue(link.waitForExistence(timeout: FestivalApp.budget(5)))
        link.tap()
        if let topic { ShellUITestSupport.openSettingsTopic(topic, showing: target, in: app) }
        XCTAssertTrue(target.waitForExistence(timeout: FestivalApp.budget(15)))
    }

    /// Measure each line's rise and return the bottom of the painted example in capture points.
    @MainActor
    private func assertLeewayExampleLinePitch(in screenshot: XCUIScreenshot, pointWidth: CGFloat) throws -> CGFloat {
        let image = try XCTUnwrap(screenshot.image.cgImage)
        let bytes = try SongsUITestSupport.bitmapPixels(image)
        var lineStarts: [Int] = []
        var inkBottom = 0
        var previousRowHasInk = false
        for y in 0..<image.height {
            let first = y * image.width * 4
            let ink = stride(from: first, to: first + image.width * 4, by: 4).count {
                bytes[$0] >= 140 && bytes[$0 + 1] >= 140 && bytes[$0 + 2] >= 140
            }
            let rowHasInk = ink > image.width / 36
            if rowHasInk, !previousRowHasInk { lineStarts.append(y) }
            if rowHasInk { inkBottom = y }
            previousRowHasInk = rowHasInk
        }
        XCTAssertEqual(lineStarts.count, 2, "The complete example wraps over two lines at Large on the covers")
        let first = try XCTUnwrap(lineStarts.first)
        let last = try XCTUnwrap(lineStarts.last)
        let pointsPerPixel = pointWidth / CGFloat(image.width)
        XCTAssertGreaterThanOrEqual(CGFloat(last - first) * pointsPerPixel, 16.5)
        return CGFloat(inkBottom) * pointsPerPixel
    }

    /// The CHOpt disclosure and reorder heading fit the reference spacing; the enlarged
    /// row still acts as one named button and reports the selection in place.
    @MainActor
    func testPathChoiceSpacingAndAccessibility() throws {
        let app = launch([
            "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off", "FST_DEBUG_FLAT_BACKDROP": "1",
        ], topic: "scoreAndPath", arguments: [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.settings.enableVisualOrder", "NO", "-fst.accessibility.reduceMotion", "YES",
        ])
        defer { app.terminate() }
        let window = app.windows.firstMatch.frame
        try XCTSkipUnless(window.width < 500 && window.height > window.width, "Requires a phone or the Duo cover")
        let identifier = "fst.settings.path-default-view"
        let choice = element(app, identifier)
        let order = app.staticTexts["CHOpt Text Path Column Order"]
        XCTAssertTrue(choice.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertTrue(choice.isHittable && choice.isEnabled)
        XCTAssertTrue([.button, .disclosureTriangle].contains(choice.elementType))
        XCTAssertEqual(choice.label, "CHOpt Path Default View")
        XCTAssertGreaterThanOrEqual(choice.frame.width, 44)
        XCTAssertEqual(choice.frame.height, window.width >= 450 ? 90.33 : 70.33, accuracy: 1)

        XCTAssertTrue(order.exists)
        let first = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "fst.settings.path-column-order.")
        ).firstMatch
        XCTAssertTrue(first.exists)
        XCTAssertEqual(first.frame.minY - order.frame.minY, 74.33, accuracy: 1)

        let value = try XCTUnwrap(choice.value as? String)
        let original = try XCTUnwrap(value.components(separatedBy: ", ").first)
        XCTAssertTrue(["Image", "Text"].contains(original))
        XCTAssertEqual(value, "\(original), Collapsed")
        let selected = app.buttons["\(identifier).\(original.lowercased())"]
        XCTAssertFalse(selected.exists)
        choice.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)).tap()
        XCTAssertEqual(choice.value as? String, "\(original), Expanded")
        XCTAssertTrue(selected.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertTrue(selected.isSelected)
        XCTAssertEqual(selected.label, original)
        XCTAssertGreaterThanOrEqual(selected.frame.height, 43.5)
        XCTAssertGreaterThan(selected.frame.minY, choice.frame.maxY)

        let alternative = original == "Image" ? "Text" : "Image"
        let unselected = app.buttons["\(identifier).\(alternative.lowercased())"]
        func leadingInset(_ button: XCUIElement) throws -> CGFloat {
            let shot = button.screenshot()
            let line = try XCTUnwrap(RecognizedText.lines(in: shot).first {
                RecognizedText.showsWhole(button.label, in: $0.text)
            })
            return line.frame.minX / shot.image.size.width * button.frame.width
        }
        XCTAssertTrue(unselected.exists && unselected.isHittable && unselected.isEnabled)
        XCTAssertFalse(unselected.isSelected)
        let originalInset = try leadingInset(selected)
        let alternativeInset = try leadingInset(unselected)
        XCTAssertEqual(originalInset, 12, accuracy: 3)
        XCTAssertEqual(alternativeInset, 12, accuracy: 3)
        unselected.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        defer { if unselected.exists && unselected.isSelected { selected.tap() } }
        XCTAssertEqual(choice.value as? String, "\(alternative), Expanded")
        XCTAssertTrue(unselected.isSelected)
        XCTAssertFalse(selected.isSelected)
        XCTAssertEqual(try leadingInset(selected), originalInset, accuracy: 2)
        XCTAssertEqual(try leadingInset(unselected), alternativeInset, accuracy: 2)
        selected.tap()
        choice.tap()
        XCTAssertEqual(choice.value as? String, value)
        XCTAssertTrue(selected.waitForNonExistence(timeout: FestivalApp.budget(5)))
        XCTAssertFalse(unselected.exists)
    }

    /// Settings changes the default for new Paths sheets; a sheet's own View choice is temporary.
    @MainActor
    func testPathDefaultAppliesToNewSheetsAndSurvivesColdLaunch() throws {
        let flags = [
            "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off", "FST_DEBUG_FLAT_BACKDROP": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
        ]
        let arguments = [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.settings.enableVisualOrder", "NO", "-fst.accessibility.reduceMotion", "YES",
        ]
        let choiceID = "fst.settings.path-default-view"
        let displayID = "fst.paths.display"
        func select(_ mode: String, in app: XCUIApplication) {
            let choice = element(app, choiceID)
            XCTAssertTrue(choice.isHittable && choice.isEnabled)
            XCTAssertEqual(choice.label, "CHOpt Path Default View")
            choice.tap()
            let option = app.buttons["\(choiceID).\(mode.lowercased())"]
            XCTAssertTrue(option.isHittable && option.isEnabled)
            option.tap()
            XCTAssertTrue(option.isSelected)
            choice.tap()
            XCTAssertEqual(choice.value as? String, "\(mode), Collapsed")
            XCTAssertFalse(option.exists)
        }
        func assertChart(_ mode: String, in app: XCUIApplication, checkpoint: String) {
            let display = element(app, displayID)
            let chart = mode == "Text"
                ? element(app, "fst.paths.text.Solo_Guitar.expert")
                : app.images["fst.paths.image"]
            XCTAssertTrue(chart.waitForExistence(timeout: FestivalApp.budget(15)), "No \(mode) chart at \(checkpoint)")
            XCTAssertTrue(display.isHittable && display.isEnabled)
            XCTAssertGreaterThanOrEqual(display.frame.width, 43.5)
            XCTAssertGreaterThanOrEqual(display.frame.height, 43.5)
            let nameAndValue = "\(display.label) \((display.value as? String) ?? "")"
            XCTAssertTrue(nameAndValue.contains("View") && nameAndValue.contains(mode), nameAndValue)
            SongsUITestSupport.record(app, name: "settings-path-default-\(checkpoint)-\(mode.lowercased())")
        }
        func assertTextValueDrawsOnOneLine(_ choice: XCUIElement) {
            let shot = choice.screenshot()
            let size = shot.image.size
            let trailing = CGRect(x: size.width * 0.8, y: 0, width: size.width * 0.2, height: size.height)
            let lines = RecognizedText.lines(in: shot, region: trailing).map(\.text)
            XCTAssertTrue(lines.contains { $0.split(separator: " ").first == "Text" },
                          "The current value must draw as one whole word: \(lines)")
        }

        let app = launch(flags, topic: "scoreAndPath", arguments: arguments)
        defer { app.terminate() }
        let window = app.windows.firstMatch.frame
        try XCTSkipUnless(window.width < 500 && window.height > window.width, "Requires a phone or the Duo cover")
        let choice = element(app, choiceID)
        XCTAssertTrue(choice.waitForExistence(timeout: FestivalApp.budget(15)))
        let value = try XCTUnwrap(choice.value as? String)
        let original = try XCTUnwrap(["Image", "Text"].first { value == "\($0), Collapsed" })
        // The wrap occurs when a row laid out with Text returns to it after showing Image.
        if original != "Text" {
            select("Text", in: app)
            app.terminate()
            app.launch()
            XCTAssertTrue(choice.waitForExistence(timeout: FestivalApp.budget(15)))
        }
        XCTAssertEqual(choice.value as? String, "Text, Collapsed")
        select("Image", in: app)
        select("Text", in: app)
        SongsUITestSupport.record(app, name: "settings-path-default-saved-text")
        assertTextValueDrawsOnOneLine(choice)

        ShellUITestSupport.tapToolbarItem(
            "fst.shell.drawer.open", overflowLabels: ["Menu", "Open Navigation"], in: app
        )
        let songs = app.buttons["fst.shell.drawer.songs"]
        XCTAssertTrue(songs.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertTrue(songs.isHittable && songs.isEnabled)
        songs.tap()
        PathsUITestSupport.openPaths(in: app)
        assertChart("Text", in: app, checkpoint: "first-open")
        PathsUITestSupport.choose("Image", in: element(app, displayID), app: app)
        assertChart("Image", in: app, checkpoint: "temporary")
        let close = app.buttons["fst.paths.close"]
        XCTAssertTrue(close.isHittable && close.isEnabled)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: FestivalApp.budget(5)))
        PathsUITestSupport.openPathsFromSongDetail(in: app)
        assertChart("Text", in: app, checkpoint: "reopened")
        app.terminate()

        let cold = launch(flags, topic: "scoreAndPath", arguments: arguments)
        defer { cold.terminate() }
        let storedChoice = element(cold, choiceID)
        XCTAssertTrue(storedChoice.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertEqual(storedChoice.value as? String, "Text, Collapsed")
        if original != "Text" { select(original, in: cold) }
    }

    /// Reorder from the grip, relaunch with the changed order, and scroll from the label.
    @MainActor
    func testPathColumnGripReorderSurvivesColdLaunch() throws {
        let flags = ["FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off", "FST_DEBUG_FLAT_BACKDROP": "1"]
        func start() -> XCUIApplication {
            launch(flags, topic: "scoreAndPath", arguments: [
                "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
                "-fst.settings.enableVisualOrder", "NO", "-fst.accessibility.reduceMotion", "YES",
            ])
        }
        func rows(in app: XCUIApplication) -> [XCUIElement] {
            ["note", "beat", "time", "od", "score"].map { element(app, "fst.settings.path-column-order.\($0)") }
        }
        func position(_ position: Int, in app: XCUIApplication) throws -> XCUIElement {
            try XCTUnwrap(rows(in: app).first { $0.value as? String == "\(position) of 5" })
        }
        func grip(_ row: XCUIElement) -> XCUICoordinate {
            row.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 24, dy: row.frame.height * 0.5))
        }
        func dragUp(_ lower: XCUIElement, over upper: XCUIElement) {
            grip(lower).press(forDuration: 0.2, thenDragTo: grip(upper),
                              withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        let app = start()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        try XCTSkipUnless(window.frame.width < 500 && window.frame.height > window.frame.width,
                          "Requires a phone or the Duo cover")
        XCTAssertTrue(rows(in: app)[0].waitForExistence(timeout: FestivalApp.budget(15)))
        let upper = try position(1, in: app)
        let lower = try position(2, in: app)
        let ids = (upper.identifier, lower.identifier)
        let labels = (upper.label, lower.label)
        positionWrappedSetting(upper, in: app)
        for row in [upper, lower] {
            XCTAssertTrue(row.isHittable && row.isEnabled)
            XCTAssertEqual(row.elementType, .staticText)
            XCTAssertGreaterThanOrEqual(row.frame.height, 43.5)
        }
        XCTAssertLessThan(upper.frame.minY, lower.frame.minY)
        SongsUITestSupport.record(app, name: "settings-chopt-columns-before")
        dragUp(lower, over: upper)
        XCTAssertEqual(lower.value as? String, "1 of 5")
        XCTAssertEqual(upper.value as? String, "2 of 5")
        XCTAssertLessThan(lower.frame.minY, upper.frame.minY)
        SongsUITestSupport.record(app, name: "settings-chopt-columns-moved")
        app.terminate()

        let cold = start()
        defer { cold.terminate() }
        let moved = element(cold, ids.1)
        XCTAssertTrue(moved.waitForExistence(timeout: FestivalApp.budget(15)))
        let displaced = element(cold, ids.0)
        positionWrappedSetting(moved, in: cold)
        let persisted = (moved.value as? String, displaced.value as? String)
        XCTAssertEqual(moved.label, labels.1)
        XCTAssertEqual(displaced.label, labels.0)
        XCTAssertLessThan(moved.frame.minY, displaced.frame.minY)
        SongsUITestSupport.record(cold, name: "settings-chopt-columns-cold")
        let beforeScroll = moved.frame.midY
        let text = moved.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        text.press(forDuration: 0.05, thenDragTo: text.withOffset(CGVector(dx: 0, dy: -75)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertLessThan(moved.frame.midY, beforeScroll - 24, "Dragging the label must scroll Settings")
        XCTAssertEqual(moved.value as? String, "1 of 5", "Dragging the label must not reorder the row")
        dragUp(displaced, over: moved)
        XCTAssertEqual(displaced.value as? String, "1 of 5")
        XCTAssertEqual(moved.value as? String, "2 of 5")
        XCTAssertEqual(persisted.0, "1 of 5")
        XCTAssertEqual(persisted.1, "2 of 5")
    }

    /// Settings changes the painted and accessible primary field of an already-loaded Songs list.
    @MainActor
    func testIndependentVisualOrderUpdatesSongsAndSurvivesColdLaunch() throws {
        let app = launch([
            "FST_DEBUG_TAB": "songs", "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_UI_TEST_CLEAR_PROFILE": "0", "FST_DEBUG_FLAT_BACKDROP": "1",
            "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off",
        ], arguments: [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.accessibility.reduceMotion", "YES", "-fst.settings.hideShop", "YES",
            "-fst.settings.showInstrumentIcons", "NO", "-fst.settings.filterInvalidScores", "NO",
            "-fst.settings.metadataScore", "YES", "-fst.settings.metadataPercentage", "YES",
            "-fst.settings.metadataPercentile", "NO", "-fst.settings.metadataStars", "NO",
            "-fst.settings.metadataSeason", "NO", "-fst.settings.metadataIntensity", "NO",
            "-fst.settings.metadataDifficulty", "NO", "-fst.settings.metadataLastPlayed", "NO",
            "-fst.songs.sortMode", "title", "-fst.songs.sortAscending", "YES",
        ])
        defer { app.terminate() }
        let window = app.windows.firstMatch.frame
        try XCTSkipUnless(window.width < 500 && window.height > window.width, "Requires a phone or the Duo cover")

        let song = app.buttons["fst.songs.row.fixture-pulse"]
        let score = SongsUITestSupport.metadataElement("score", in: app)
        let accuracy = SongsUITestSupport.metadataElement("accuracy", in: app)
        let toggle = app.switches["fst.settings.enable-visual-order"]
        let scoreRow = element(app, "fst.settings.song-row-order.score")
        let percentageRow = element(app, "fst.settings.song-row-order.percentage")

        func assertSongOrder(scoreFirst: Bool, checkpoint: String) {
            XCTAssertTrue(score.waitForExistence(timeout: FestivalApp.budget(15)))
            XCTAssertTrue(accuracy.exists && song.isHittable)
            XCTAssertTrue(score.label.hasPrefix("Score "))
            XCTAssertTrue(accuracy.label.localizedCaseInsensitiveContains("accuracy"))
            let ordered = scoreFirst ? [score, accuracy] : [accuracy, score]
            let labels = ordered.map(\.label)
            let pattern = labels.map(NSRegularExpression.escapedPattern(for:)).joined(separator: ".*")
            let order = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label MATCHES %@", "(?s).*\(pattern).*"), object: song
            )
            XCTAssertEqual(XCTWaiter.wait(for: [order], timeout: FestivalApp.budget(4)), .completed,
                           "\(checkpoint) must read \(labels) in order; actual: \(song.label)")
            XCTAssertLessThan(ordered[0].frame.midY, ordered[1].frame.midY, "The primary pill moves above the secondary one")
            XCTAssertGreaterThanOrEqual(song.frame.height, 44)
            SongsUITestSupport.record(app, name: "settings-visual-order-songs-\(checkpoint)")
        }
        func moveToFirst(_ lower: XCUIElement, above upper: XCUIElement) {
            positionWrappedSetting(upper, in: app)
            for row in [lower, upper] {
                XCTAssertTrue(row.isHittable)
                XCTAssertEqual(row.elementType, .staticText)
                XCTAssertGreaterThanOrEqual(row.frame.height, 43.5)
            }
            func grip(_ row: XCUIElement) -> XCUICoordinate {
                row.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 24, dy: row.frame.height * 0.5))
            }
            grip(lower).press(forDuration: 0.2, thenDragTo: grip(upper),
                              withVelocity: .slow, thenHoldForDuration: 0.2)
            XCTAssertEqual(lower.value as? String, "1 of 2")
            XCTAssertEqual(upper.value as? String, "2 of 2")
            XCTAssertLessThan(lower.frame.minY, upper.frame.minY)
        }

        XCTAssertTrue(song.waitForExistence(timeout: FestivalApp.budget(15)))
        navigateViaDrawer("settings", to: toggle, in: app, topic: "appSettings")
        XCTAssertEqual(toggle.elementType, .switch)
        XCTAssertTrue(toggle.label.hasPrefix("Enable Independent Song Row Visual Order"))
        let originalState = try XCTUnwrap(toggle.value as? String)
        SongsUITestSupport.setSwitch(toggle, to: "1")
        XCTAssertTrue(scoreRow.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertEqual(scoreRow.label, "Score")
        XCTAssertEqual(percentageRow.label, "Percentage")
        let originallyScoreFirst = scoreRow.value as? String == "1 of 2"
        if !originallyScoreFirst { moveToFirst(scoreRow, above: percentageRow) }
        navigateViaDrawer("songs", to: song, in: app)
        assertSongOrder(scoreFirst: true, checkpoint: "before")

        navigateViaDrawer("settings", to: toggle, in: app, topic: "appSettings")
        positionWrappedSetting(scoreRow, in: app)
        SongsUITestSupport.record(app, name: "settings-visual-order-before")
        moveToFirst(percentageRow, above: scoreRow)
        SongsUITestSupport.record(app, name: "settings-visual-order-changed")
        navigateViaDrawer("songs", to: song, in: app)
        assertSongOrder(scoreFirst: false, checkpoint: "changed")
        app.terminate()
        app.launch()
        assertSongOrder(scoreFirst: false, checkpoint: "cold")

        navigateViaDrawer("settings", to: toggle, in: app, topic: "appSettings")
        XCTAssertEqual(toggle.value as? String, "1")
        SongsUITestSupport.reveal(toggle, in: app, scrollingUp: false)
        SongsUITestSupport.setSwitch(toggle, to: "0")
        XCTAssertTrue(scoreRow.waitForNonExistence(timeout: FestivalApp.budget(5)))
        navigateViaDrawer("songs", to: song, in: app)
        assertSongOrder(scoreFirst: true, checkpoint: "switched-off")

        navigateViaDrawer("settings", to: toggle, in: app, topic: "appSettings")
        SongsUITestSupport.setSwitch(toggle, to: "1")
        XCTAssertTrue(percentageRow.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertEqual(percentageRow.value as? String, "1 of 2", "Switching off must keep the saved custom order")
        if originallyScoreFirst { moveToFirst(scoreRow, above: percentageRow) }
        SongsUITestSupport.reveal(toggle, in: app, scrollingUp: false)
        SongsUITestSupport.setSwitch(toggle, to: originalState)
    }

    /// Settings uses the app's blue tint without changing the native switch's spoken state.
    @MainActor
    func testEnabledInstrumentSwitchUsesAppTint() throws {
        let app = launch(["FST_UI_TEST_RESET_SONG_CARDS": "1", "FST_UI_TEST_RESET_VISUALS": "1"], topic: "appSettings")
        defer { app.terminate() }
        let toggle = app.switches["fst.settings.show-instrument-icons"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 20))
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertTrue(toggle.label.hasPrefix("Show Instrument Icons"))
        XCTAssertGreaterThan(try bluePixels(in: toggle), 50, "the native switch draws its enabled track in blue")
    }

    /// The wrapped Settings description draws at the reference's line pitch, and
    /// remains fully readable in the same switch element at AX5.
    @MainActor
    func testWrappedSettingDescriptionKeepsNativeLeadingAndScales() throws {
        let description = "Display instrument icons on each song row showing which parts have leaderboard scores or FCs."
        func read(largeText: Bool) throws -> CGFloat {
            let app = launch(["FST_UI_TEST_RESET_VISUALS": "1"], topic: "appSettings", largeText: largeText)
            defer { app.terminate() }
            let toggle = app.switches["fst.settings.show-instrument-icons"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 15))
            if largeText {
                positionWrappedSetting(toggle, in: app)
                SongsUITestSupport.record(app, name: "settings-wrapped-description-ax5")
            }
            XCTAssertTrue(toggle.isHittable)
            XCTAssertEqual(toggle.value as? String, "1")
            XCTAssertGreaterThanOrEqual(toggle.frame.height, 44)
            let reading = RecognizedText.recognize(toggle, label: description, frame: toggle.frame)
            let displayHeight = try XCTUnwrap(RecognizedText.recognizeLine("Display", in: toggle).lineHeight)
            if largeText, !RecognizedText.showsWhole(description, in: reading.text) {
                // The folded cover may be shorter than the description. Require overlapping
                // chunks from the same row so missing or clipped words still fail the test.
                let first = "Display instrument icons on each song row showing which parts"
                let last = "showing which parts have leaderboard scores or FCs."
                XCTAssertTrue(RecognizedText.showsWhole(first, in: reading.text), reading.text ?? "No start")
                let window = app.windows.firstMatch
                dragSettings(in: window, by: -window.frame.height / 3)
                let tail = RecognizedText.recognize(toggle, label: last, frame: toggle.frame)
                XCTAssertTrue(RecognizedText.showsWhole(last, in: tail.text), tail.text ?? "No end")
                SongsUITestSupport.record(app, name: "settings-wrapped-description-ax5-end")
            } else {
                XCTAssertTrue(RecognizedText.showsWhole(description, in: reading.text), reading.text ?? "No rendered text")
            }
            if !largeText {
                let lines = RecognizedText.lines(in: toggle.screenshot())
                let first = try XCTUnwrap(lines.firstIndex { $0.text.localizedCaseInsensitiveContains("Display") })
                let last = try XCTUnwrap(lines.lastIndex { RecognizedText.showsWhole("FCs", in: $0.text) })
                XCTAssertGreaterThan(last, first)
                let pitch = (lines[last].frame.midY - lines[first].frame.midY) / CGFloat(last - first)
                XCTAssertGreaterThanOrEqual(pitch, 19, "Reference subheadline lines are 20 pt apart at Large")
                XCTAssertLessThanOrEqual(pitch, 21.5, "Do not add paragraph spacing between wrapped lines")
            }
            return displayHeight
        }

        let regular = try read(largeText: false)
        let large = try read(largeText: true)
        XCTAssertGreaterThanOrEqual(large / regular, RecognizedText.minimumGrowth)
    }

    /// Centers a tall row for a whole-copy screenshot without flinging it through the header.
    @MainActor
    private func positionWrappedSetting(_ row: XCUIElement, in app: XCUIApplication) {
        let window = app.windows.firstMatch
        let bounds = window.frame
        for _ in 0..<4 {
            let frame = row.frame
            let center = bounds.minY + bounds.height * 0.52
            let offset = max(-bounds.height * 0.35, min(bounds.height * 0.35, center - frame.midY))
            if abs(offset) < 24 { break }
            dragSettings(in: window, by: offset)
        }
    }

    @MainActor
    private func dragSettings(in window: XCUIElement, by offset: CGFloat) {
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: offset)),
                    withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    @MainActor
    private func bluePixels(in element: XCUIElement) throws -> Int {
        let image = try XCTUnwrap(element.screenshot().image.cgImage)
        let pixels = try SongsUITestSupport.bitmapPixels(image)
        return stride(from: 0, to: pixels.count, by: 4).filter { offset in
            let red = Int(pixels[offset]), green = Int(pixels[offset + 1]), blue = Int(pixels[offset + 2])
            return blue > 140 && blue > green + 35 && green > red + 30
        }.count
    }

    /// A disabled setting communicates that state visually and ignores the same label tap that works when enabled.
    @MainActor
    func testShopHighlightLabelDimsAndDoesNotToggleWhileDisabled() throws {
        let app = launch(["FST_UI_TEST_RESET_SONG_CARDS": "1", "FST_UI_TEST_RESET_VISUALS": "1"], topic: "itemShop")
        defer { app.terminate() }
        let hide = app.switches["fst.settings.hide-shop"]
        let highlights = app.switches["fst.settings.shop-highlights"]
        SongsUITestSupport.reveal(highlights, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(hide, to: "0")
        XCTAssertTrue(highlights.isEnabled)
        XCTAssertTrue(highlights.label.hasPrefix("Highlight Shop Items"))
        XCTAssertGreaterThanOrEqual(highlights.frame.height, 43.5)
        let original = try XCTUnwrap(highlights.value as? String)
        let flipped = original == "1" ? "0" : "1"
        let label = highlights.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        let enabled = try labelBrightness(of: highlights)
        label.tap()
        XCTAssertEqual(highlights.value as? String, flipped)
        label.tap()
        XCTAssertEqual(highlights.value as? String, original)

        SongsUITestSupport.setSwitch(hide, to: "1")
        XCTAssertFalse(highlights.isEnabled)
        let disabled = try labelBrightness(of: highlights)
        XCTAssertLessThan(disabled, enabled * 0.8, "disabled Settings text is distinct from enabled text")
        label.tap()
        XCTAssertEqual(highlights.value as? String, original)
        SongsUITestSupport.setSwitch(hide, to: "0")
        XCTAssertTrue(highlights.isEnabled)
        XCTAssertGreaterThan(try labelBrightness(of: highlights), disabled * 1.25)
    }

    @MainActor
    private func labelBrightness(of toggle: XCUIElement) throws -> Double {
        let image = try XCTUnwrap(toggle.screenshot().image.cgImage)
        let label = try XCTUnwrap(image.cropping(to: CGRect(
            x: 0, y: 0, width: image.width * 2 / 3, height: image.height
        )))
        return try SongsUITestSupport.measuredTextContrast(in: SongsUITestSupport.bitmapPixels(label)).text
    }

    /// Settings fields fit beside the real folded Duo rail, rather than scrolling beneath it.
    @MainActor
    func testFoldedSettingsSwitchAndReorderRowsStayClearOfTheRail() throws {
        let device = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? UIDevice.current.name
        try XCTSkipUnless(device.contains("Duo"), "Requires the iPhone Duo simulator")
        let app = launch(["FST_UI_TEST_RESET_SONG_CARDS": "1"])
        defer { app.terminate() }
        let window = app.windows.firstMatch.frame
        try XCTSkipUnless([window.width.rounded(), window.height.rounded()] == [466, 678],
                          "Requires the folded Duo portrait window")
        let settingsButtons = app.buttons.matching(NSPredicate(format: "label == %@", "Settings"))
        XCTAssertTrue(settingsButtons.firstMatch.waitForExistence(timeout: 15))
        let railButton = try XCTUnwrap(settingsButtons.allElementsBoundByIndex.first {
            $0.frame.midX > window.maxX - 80 && $0.frame.width > 0
        })
        let toggle = app.switches["fst.settings.show-instrument-icons"]
        ShellUITestSupport.openSettingsTopic("appSettings", showing: toggle, in: app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 15))
        XCTAssertTrue(toggle.isHittable)
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertLessThanOrEqual(toggle.frame.maxX, railButton.frame.minX)
        let note = element(app, "fst.settings.path-column-order.note")
        ShellUITestSupport.leaveSettingsTopic(in: app)
        ShellUITestSupport.openSettingsTopic("scoreAndPath", showing: note, in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        XCTAssertEqual(note.label, "Note")
        XCTAssertEqual(note.value as? String, "1 of 5")
        XCTAssertLessThanOrEqual(note.frame.maxX, railButton.frame.minX)

        let invalid = app.switches["fst.settings.filter-invalid-scores"]
        SongsUITestSupport.reveal(invalid, in: app, scrollingUp: true)
        positionWrappedSetting(invalid, in: app)
        XCTAssertTrue(invalid.isHittable)
        XCTAssertTrue(invalid.label.hasPrefix("Filter Invalid Scores"))
        XCTAssertEqual(invalid.value as? String, "0")
        XCTAssertLessThanOrEqual(invalid.frame.maxX, railButton.frame.minX)
        let lines = RecognizedText.lines(in: invalid.screenshot()).map(\.text)
        XCTAssertTrue(lines.contains { RecognizedText.showsWhole("values based on the maximum score", in: $0) },
                      "The default-size description should wrap without an extra line on the cover: \(lines)")
    }

    /// The page's switches are named, stateful switch elements at least 44 pt tall; its link rows
    /// are buttons with a hint; the section headings are headings; Highlight Shop Items follows
    /// Hide Item Shop.
    @MainActor
    func testSettingsRowsAreNamedStatefulAndLargeEnough() throws {
        let app = launch()
        let groups = [
            ("appSettings", ["show-instrument-icons", "enable-visual-order"]),
            ("scoreAndPath", ["filter-invalid-scores"]),
            ("leaderboard", ["experimental-ranks"]),
            ("accessibility", ["reduce-motion", "disable-artwork-animation", "more-contrast", "less-transparency"]),
            ("itemShop", ["hide-shop", "shop-highlights"]),
        ]
        for (topic, ids) in groups {
            ShellUITestSupport.openSettingsTopic(topic, showing: app.switches["fst.settings.\(ids[0])"], in: app)
            for id in ids {
                let toggle = app.switches["fst.settings.\(id)"]
                SongsUITestSupport.reveal(toggle, in: app, scrollingUp: true)
                XCTAssertFalse(toggle.label.isEmpty, "\(id) has no label")
                XCTAssertTrue(["0", "1"].contains(toggle.value as? String ?? ""), "\(id) has no on/off value")
                XCTAssertGreaterThanOrEqual(toggle.frame.height, 43.5, "\(id) target height")
            }
            if topic != "itemShop" { ShellUITestSupport.leaveSettingsTopic(in: app) }
        }
        let hide = app.switches["fst.settings.hide-shop"]
        SongsUITestSupport.reveal(hide, in: app, scrollingUp: true)
        let highlights = app.switches["fst.settings.shop-highlights"]
        SongsUITestSupport.setSwitch(hide, to: "1")
        XCTAssertFalse(highlights.isEnabled, "Highlight Shop Items follows Hide Item Shop")
        SongsUITestSupport.setSwitch(hide, to: "0")
        XCTAssertTrue(highlights.isEnabled)
        ShellUITestSupport.leaveSettingsTopic(in: app)
        let privacy = app.buttons["fst.settings.privacy-policy"]
        SongsUITestSupport.reveal(privacy, in: app, scrollingUp: false)
        XCTAssertFalse(privacy.label.isEmpty, "fst.settings.privacy-policy has no label")
        XCTAssertGreaterThanOrEqual(privacy.frame.height, 43.5, "fst.settings.privacy-policy target height")
        XCTAssertFalse(app.buttons["fst.settings.licenses"].exists,
                       "Settings hides Third-Party Licenses when the build uses none")
        SongsUITestSupport.record(app, name: "settings-rows")
    }

    /// Reset App Settings restores a changed switch and the path default view, and asks first.
    @MainActor
    func testResetRestoresDefaultsAfterConfirmation() throws {
        let app = launch()
        let motion = app.switches["fst.settings.reduce-motion"]
        ShellUITestSupport.openSettingsTopic("accessibility", showing: motion, in: app)
        XCTAssertTrue(motion.waitForExistence(timeout: 20))
        SongsUITestSupport.reveal(motion, in: app, scrollingUp: true)
        let original = motion.value as? String ?? "0"
        SongsUITestSupport.setSwitch(motion, to: "1")
        ShellUITestSupport.leaveSettingsTopic(in: app)
        let reset = app.buttons["fst.settings.reset"]
        SongsUITestSupport.reveal(reset, in: app, scrollingUp: false)
        reset.tap()
        let confirmations = app.buttons.matching(NSPredicate(format: "label == %@", "Reset App Settings"))
        let dialog = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count > 1"), object: confirmations)
        XCTAssertEqual(XCTWaiter.wait(for: [dialog], timeout: 10), .completed, "Reset asks before it acts")
        let confirm = try XCTUnwrap(
            confirmations.allElementsBoundByIndex.first { $0.isHittable && $0.identifier != "fst.settings.reset" }
        )
        confirm.tap()
        ShellUITestSupport.openSettingsTopic("accessibility", showing: motion, in: app)
        SongsUITestSupport.reveal(motion, in: app, scrollingUp: true)
        XCTAssertEqual(motion.value as? String, "0", "Reset restores Reduce Motion (was \(original))")
    }

    // MARK: - Privacy Policy and Licenses

    /// The shared display-edge item owns account and page controls while each pane keeps
    /// its local title and Back.
    @MainActor
    func testSplitLicensesKeepsAccountControlsInSettings() throws {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { if isPad { XCUIDevice.shared.orientation = .portrait } }
        let app = launch([
            "FST_DEBUG_ROUTE": "licenses",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_UI_TEST_RESET_VISUALS": "1",
        ])
        defer { app.terminate() }
        if isPad { WindowResize.fill(app) }
        let window = app.windows.firstMatch.frame
        try XCTSkipUnless(window.width >= 720 && window.width > window.height,
                          "Requires a landscape iPad or unfolded landscape Duo")
        try assertSplitLicensesKeepsAccountControlsInSettings(in: app, window: window)
        #if FST_UIKIT_PORT
        let row = app.buttons["fst.settings.topic.appSettings"]
        let icons = app.switches["fst.settings.show-instrument-icons"]
        ShellUITestSupport.openSettingsTopic("appSettings", showing: icons, in: app)
        XCTAssertTrue(row.isSelected)
        let pane = element(app, "fst.split.trailing")
        XCTAssertLessThanOrEqual(row.frame.maxX, pane.frame.minX)
        XCTAssertGreaterThanOrEqual(icons.frame.minX, pane.frame.minX)
        ShellUITestSupport.leaveSettingsTopic(in: app)
        XCTAssertTrue(element(app, "fst.settings.placeholder").exists)
        XCTAssertTrue(row.isHittable && !row.isSelected)
        #endif
    }

    /// Reuse the Licenses routing assertions for a wide Settings split.
    ///
    /// - Parameters:
    ///   - app: The running Settings app with Licenses open.
    ///   - window: The live app window.
    ///   - initialPlaceholderFrame: The placeholder frame before Licenses opened, when known.
    ///   - initialDisplayEdgeFrames: Display-edge frames before Licenses opened, when known.
    ///   - captureRestored: Captures the restored placeholder before invariance assertions.
    @MainActor
    private func assertSplitLicensesKeepsAccountControlsInSettings(
        in app: XCUIApplication,
        window: CGRect,
        initialPlaceholderFrame: CGRect? = nil,
        initialDisplayEdgeFrames: [String: CGRect]? = nil,
        captureRestored: (() -> Void)? = nil
    ) throws {
        let pane = element(app, "fst.split.trailing")
        XCTAssertTrue(pane.waitForExistence(timeout: 10), "Detail opens in the trailing pane")
        let note = app.staticTexts["fst.licenses.empty"].exists
            ? app.staticTexts["fst.licenses.empty"]
            : app.staticTexts["fst.privacy-policy.effective-date"]
        XCTAssertTrue(note.waitForExistence(timeout: 10), "Detail content opens beside Settings")
        if note.identifier == "fst.privacy-policy.effective-date" {
            XCTAssertTrue(app.buttons["fst.settings.privacy-policy"].isSelected, "Privacy Policy keeps its list selection")
        } else {
            XCTAssertFalse(app.buttons["fst.settings.licenses"].exists,
                           "Settings hides Third-Party Licenses when the build uses none")
        }
        let rootBack = app.buttons.matching(identifier: SplitBandUITestSupport.rootBackID)
        XCTAssertTrue(rootBack.firstMatch.waitForExistence(timeout: 20),
                      "Licenses detail owns native trailing Back")
        XCTAssertEqual(rootBack.count, 1, "Licenses has one accessible root Back")
        let reading = RecognizedText.recognize(note, label: note.label, frame: note.frame)
        XCTAssertTrue(RecognizedText.showsWhole(note.label, in: reading.text), "The entire note must fit in the detail pane")
        #if FST_UIKIT_PORT
        let leadingRow = app.buttons["fst.settings.topic.appSettings"]
        #else
        let leadingRow = app.switches["fst.settings.show-instrument-icons"]
        #endif
        XCTAssertTrue(leadingRow.waitForExistence(timeout: 10))
        XCTAssertTrue(leadingRow.isHittable)
        XCTAssertLessThanOrEqual(leadingRow.frame.maxX, pane.frame.minX,
                                 "The Settings row stays inside its leading pane")
        XCTAssertEqual(rootBack.firstMatch.label, "Back")
        XCTAssertTrue(rootBack.firstMatch.isHittable)
        XCTAssertTrue(pane.frame.contains(CGPoint(
            x: rootBack.firstMatch.frame.midX, y: rootBack.firstMatch.frame.midY
        )), "root Back belongs to the trailing pane's chrome")
        XCTAssertGreaterThan(try bluePixels(in: rootBack.firstMatch), 20, "split Back uses the app accent")
        let drawer = app.buttons["fst.shell.drawer.open"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 10), "the split keeps the drawer action")
        XCTAssertTrue(drawer.isHittable)
        XCTAssertNotEqual(drawer.frame, rootBack.firstMatch.frame, "split Back and Drawer stay separate actions")
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertLessThan(
                rootBack.firstMatch.frame.midY, drawer.frame.midY,
                "native primary navigation leads the Duo rail"
            )
        }
        let displayEdgeInDetail = assertDisplayEdgeChrome(
            in: app, edgeMinX: pane.frame.minX, selectedAccount: true
        )
        let settingsTitle = app.navigationBars["Settings"].staticTexts["Settings"].firstMatch
        XCTAssertTrue(settingsTitle.waitForExistence(timeout: 5))
        XCTAssertLessThan(
            settingsTitle.frame.maxX, pane.frame.minX, "the Settings title remains in the leading pane"
        )
        rootBack.firstMatch.tap()
        let restoredPlaceholder = element(app, "fst.settings.placeholder")
        XCTAssertTrue(restoredPlaceholder.waitForExistence(timeout: 10))
        captureRestored?()
        XCTAssertFalse(rootBack.firstMatch.exists)
        XCTAssertFalse(note.exists)
        let restoredDisplayEdge = assertDisplayEdgeChrome(
            in: app, edgeMinX: window.midX, selectedAccount: true
        )
        XCTAssertEqual(displayEdgeInDetail.keys.sorted(), restoredDisplayEdge.keys.sorted(),
                       "detail and placeholder keep the same display-edge controls")
        if let initialPlaceholderFrame {
            XCTAssertTrue(
                Self.sameFrame(initialPlaceholderFrame, restoredPlaceholder.frame),
                "Licenses Back did not restore the placeholder frame: "
                    + "\(initialPlaceholderFrame) -> \(restoredPlaceholder.frame)"
            )
        }
        if let initialDisplayEdgeFrames {
            XCTAssertEqual(initialDisplayEdgeFrames.keys.sorted(), restoredDisplayEdge.keys.sorted())
            for (identifier, initial) in initialDisplayEdgeFrames {
                let restored = try XCTUnwrap(restoredDisplayEdge[identifier])
                XCTAssertTrue(
                    Self.sameFrame(initial, restored),
                    "Licenses Back moved \(identifier) from its placeholder position: "
                        + "\(initial) -> \(restored)"
                )
            }
        }
    }

    #if FST_UIKIT_PORT
    /// The status stays on one line when its value stacks on a narrow, large-text page.
    @MainActor
    func testUpdatingServiceStatePaintsOneLineAtAX5() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FST_SERVICE_INFO_DISCOVERY_TEST"] == "1",
                          "Opt in with TEST_RUNNER_FST_SERVICE_INFO_DISCOVERY_TEST=1 and the discovery fixture")
        let app = launch(["FST_DEBUG_ROUTE": "settingsTopic:serviceInfo"], largeText: true)
        let window = app.windows.firstMatch
        let viewport = window.frame
        try XCTSkipUnless(viewport.width < 600, "Use a narrow Settings page or the physical Duo cover")
        let state = element(app, "fst.settings.service-info.state")
        let phase = element(app, "fst.settings.service-info.phase")
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            state.exists && state.value as? String == "Updating" && phase.exists
        }, "Run against mock_service.py --service-info-discovery")

        // At AX5 the top of the state row can be visible while its value is still below the screen.
        let target = viewport.midY + viewport.height * 0.15
        for _ in 0..<8 {
            let remaining = target - phase.frame.minY
            if abs(remaining) < 24 { break }
            let limit = viewport.height * 0.35
            dragSettings(in: window, by: max(-limit, min(limit, remaining)))
        }
        XCTAssertEqual(phase.frame.minY, target, accuracy: 50, "Scroll the end of the state row into view")
        XCTAssertEqual(state.elementType, .staticText)
        XCTAssertTrue(state.label.hasPrefix("Leaderboard Service State, "))
        XCTAssertLessThanOrEqual(state.frame.maxY, phase.frame.minY)
        SongsUITestSupport.record(app, name: "settings-service-updating-ax5")
        let updating = try XCTUnwrap(
            RecognizedText.lines(in: state.screenshot(), matching: ["Updating"]).first,
            "Updating should paint as one complete word, not wrap beside its spinner"
        )
        XCTAssertEqual(updating.frame.minX, 0, accuracy: 6, "The value stacks at the leading edge at AX5 on a narrow pane")
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// On the real unfolded portrait display, a service update paints a complete value.
    @MainActor
    func testPhysicalDuoPortraitServiceUpdatePaintsOneLine() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && environment["FST_SERVICE_INFO_DISCOVERY_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let orientation = device.orientation
        let angle = hinge.angle
        device.orientation = .landscapeLeft
        hinge.angle = .pi
        let app = launch(topic: "serviceInfo", largeText: true)
        defer {
            app.terminate()
            device.orientation = orientation
            hinge.angle = angle
        }
        let state = element(app, "fst.settings.service-info.state")
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            app.windows.firstMatch.frame.size == CGSize(width: 669, height: 951)
                && abs(hinge.angle - .pi) < 0.05 && state.exists && state.value as? String == "Updating"
        }, "Expected the real inner portrait display with the discovery fixture")
        XCTAssertEqual(state.elementType, .staticText)
        XCTAssertTrue(state.label.hasPrefix("Leaderboard Service State, "))
        XCTAssertEqual(RecognizedText.lines(in: state.screenshot(), matching: ["Updating"]).count, 1)
        SongsUITestSupport.record(app, name: "settings-service-updating-duo-portrait-ax5")
    }
    #endif

    /// The trailing Settings placeholder reads its heading and complete instruction, not its icon.
    @MainActor
    func testWideSettingsPlaceholderScalesAndReadsInOrder() throws {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { if isPad { XCUIDevice.shared.orientation = .portrait } }
        try assertWideSettingsPlaceholderScalesAndReadsInOrder(window: { app in
            let window = app.windows.firstMatch.frame
            try XCTSkipUnless(
                window.width >= 720 && window.width > window.height,
                "Requires a landscape iPad or inner landscape Duo"
            )
            return window
        })
    }
    #endif

    #if FST_UIKIT_PORT && compiler(>=6.4.4) && targetEnvironment(simulator)
    /// The same Settings selection becomes a compact push and returns to the split.
    @MainActor
    func testPhysicalDuoSettingsTopicSurvivesChangingPaneShape() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let initialAngle = hinge.angle
        let initialOrientation = device.orientation
        device.orientation = .portrait
        hinge.angle = .pi / 2
        let app = launch(["FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off"])
        defer {
            app.terminate()
            device.orientation = initialOrientation
            hinge.angle = initialAngle
        }
        let window = app.windows.firstMatch
        let placeholder = element(app, "fst.settings.placeholder")
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            window.frame.size == CGSize(width: 951, height: 669) && placeholder.exists
        })
        let row = app.buttons["fst.settings.topic.scoreAndPath"]
        let path = app.buttons["fst.settings.path-default-view"]
        ShellUITestSupport.openSettingsTopic("scoreAndPath", showing: path, in: app)
        XCTAssertTrue(row.isSelected)
        let original = try XCTUnwrap(path.value as? String)
        recordPhysicalDuoSettings(in: app, hinge: hinge, phase: "score-path-book")

        hinge.angle = 0
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            window.frame.size == CGSize(width: 466, height: 678) && path.isHittable && !row.isHittable
        })
        XCTAssertEqual(path.value as? String, original)
        XCTAssertTrue(ShellUITestSupport.backButton(in: app).isHittable)
        SongsUITestSupport.record(app, name: "physical-duo-settings-score-path-cover")

        hinge.angle = .pi
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            window.frame.size == CGSize(width: 951, height: 669) && path.isHittable && row.isSelected
        })
        XCTAssertEqual(path.value as? String, original)
        recordPhysicalDuoSettings(in: app, hinge: hinge, phase: "score-path-restored")
        ShellUITestSupport.leaveSettingsTopic(in: app)
        XCTAssertTrue(placeholder.waitForExistence(timeout: 10))
        XCTAssertTrue(row.isHittable && !row.isSelected)
    }

    /// The real flat Duo keeps Settings' selected-account rail while the placeholder scales
    /// and Licenses Back restores it without a debug window.
    @MainActor
    func testPhysicalDuoWideSettingsPlaceholderScalesAndRestoresAfterLicensesBack() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo with the plain loopback fixture"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let fixture = try XCTUnwrap(URLComponents(string: SongsUITestSupport.fixtureURL))
        try XCTSkipUnless(
            fixture.scheme == "http" && fixture.host == "127.0.0.1" && fixture.port != nil,
            "The physical Settings journey requires an owned loopback fixture"
        )
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge, "The Duo simulator has no XCUIHinge")
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }

        device.orientation = .portrait
        hinge.angle = .pi
        try assertWideSettingsPlaceholderScalesAndReadsInOrder(
            environment: [
                "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
                "FST_UI_TEST_CLEAR_PROFILE": "0",
                "FST_UI_TEST_RESET_VISUALS": "1",
            ],
            selectedAccount: true,
            recordingPrefix: "physical-duo-settings-split-placeholder",
            window: { app in
                let window = app.windows.firstMatch
                XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                    abs(hinge.angle - .pi) < 0.05
                        && abs(window.frame.width - 951) < 1
                        && abs(window.frame.height - 669) < 1
                }, "Expected the live 951x669 inner window, got \(window.frame) at \(hinge.angle) rad")
                return window.frame
            },
            capture: { app, phase in
                self.recordPhysicalDuoSettings(in: app, hinge: hinge, phase: phase)
            },
            exercise: { app, window, phase in
                guard phase == "large" else { return }
                @MainActor
                func revealInSettingsScroll(
                    _ target: XCUIElement,
                    type: XCUIElement.ElementType
                ) {
                    let identifier = target.identifier
                    let ancestors = app.scrollViews.containing(
                        type, identifier: identifier
                    )
                    XCTAssertEqual(
                        ancestors.count, 1,
                        "\(identifier) must have one Settings scroll ancestor"
                    )
                    let settingsScroll = ancestors.firstMatch
                    let swipeUpFirst = target.frame.midY >= settingsScroll.frame.midY
                    for direction in [swipeUpFirst, !swipeUpFirst] {
                        for _ in 0..<8 {
                            if target.isHittable && settingsScroll.frame.contains(target.frame) {
                                return
                            }
                            if direction {
                                settingsScroll.swipeUp()
                            } else {
                                settingsScroll.swipeDown()
                            }
                        }
                    }
                    let targetFrame = target.frame
                    let scrollFrame = settingsScroll.frame
                    let reachable = target.isHittable && scrollFrame.contains(targetFrame)
                    XCTAssertTrue(
                        reachable,
                        "\(identifier) is not reachable in its Settings scroll view: "
                            + "\(targetFrame) within \(scrollFrame)"
                    )
                }
                let privacy = app.buttons["fst.settings.privacy-policy"]
                XCTAssertTrue(privacy.waitForExistence(timeout: 10))
                XCTAssertFalse(app.buttons["fst.settings.licenses"].exists)
                let placeholder = self.element(app, "fst.settings.placeholder")
                XCTAssertTrue(placeholder.waitForExistence(timeout: 10))
                let initialPlaceholderFrame = placeholder.frame
                let initialDisplayEdgeFrames = self.assertDisplayEdgeChrome(
                    in: app, edgeMinX: window.midX, selectedAccount: true
                )
                revealInSettingsScroll(privacy, type: .button)
                XCTAssertTrue(privacy.isHittable)
                privacy.tap()
                let appSettings = app.buttons["fst.settings.topic.appSettings"]
                XCTAssertTrue(appSettings.waitForExistence(timeout: 10))
                revealInSettingsScroll(appSettings, type: .button)
                self.recordPhysicalDuoSettings(
                    in: app, hinge: hinge, phase: "\(phase)-licenses-open"
                )
                try self.assertSplitLicensesKeepsAccountControlsInSettings(
                    in: app,
                    window: window,
                    initialPlaceholderFrame: initialPlaceholderFrame,
                    initialDisplayEdgeFrames: initialDisplayEdgeFrames,
                    captureRestored: {
                        self.recordPhysicalDuoSettings(
                            in: app, hinge: hinge, phase: "\(phase)-licenses-back"
                        )
                    }
                )
            }
        )
    }

    /// Capture the physical inner display and accessibility hierarchy for one settled state.
    ///
    /// - Parameters:
    ///   - app: The running Settings app.
    ///   - hinge: The physical Duo hinge.
    ///   - phase: Attachment name suffix.
    @available(iOS 27.3, *)
    @MainActor
    private func recordPhysicalDuoSettings(
        in app: XCUIApplication,
        hinge: XCUIHinge,
        phase: String
    ) {
        let screenshot = XCUIScreen.main.screenshot()
        let size = screenshot.image.size
        XCTAssertEqual(
            min(size.width, size.height) / max(size.width, size.height),
            669.0 / 951.0,
            accuracy: 0.002,
            "The active panel must be the inner display"
        )
        let image = XCTAttachment(screenshot: screenshot)
        image.name = "physical-duo-settings-\(phase)-inner-framebuffer"
        image.lifetime = .keepAlways
        add(image)
        let hierarchy = XCTAttachment(
            string: "angle=\(hinge.angle); window=\(app.windows.firstMatch.frame)\n\(app.debugDescription)"
        )
        hierarchy.name = "physical-duo-settings-\(phase)-accessibility"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
    }
    #endif

    /// Privacy Policy opens as a sheet with its effective date and first section, a title, and a
    /// Close that dismisses it.
    @MainActor
    func testPrivacyPolicyOpensAsASheetAndCloses() throws {
        let app = launch()
        let row = app.buttons["fst.settings.privacy-policy"]
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        SongsUITestSupport.reveal(row, in: app, scrollingUp: false)
        row.tap()
        let date = element(app, "fst.privacy-policy.effective-date")
        XCTAssertTrue(date.waitForExistence(timeout: 10), "Effective date")
        XCTAssertTrue(element(app, "fst.privacy-policy.section.overview").exists, "First section heading")
        let close = app.buttons["fst.privacy-policy.close"]
        XCTAssertTrue(close.exists)
        // The shared sheet's system Close (Design lane) is a 36 pt glass button.
        XCTAssertGreaterThanOrEqual(close.frame.height, 35.5)
        SongsUITestSupport.record(app, name: "privacy-policy-sheet")
        close.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: close)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed)
    }

    #if FST_UIKIT_PORT
    /// Scrolling to the end of Settings exposes named links with readable descriptions and
    /// full row targets.
    @MainActor
    func testStandaloneLinksKeepCompactRowsAndFullSizeTargets() throws {
        let title = "Privacy Policy"
        let description = "How Festival Score Tracker handles your information."

        func read(largeText: Bool) throws -> CGFloat {
            let app = launch(largeText: largeText)
            defer { app.terminate() }
            XCTAssertTrue(app.buttons["fst.settings.topic.appSettings"].waitForExistence(timeout: 15))
            XCTAssertFalse(app.buttons["fst.quick-links.open"].exists, "Settings must not offer Quick Links")

            let row = app.buttons["fst.settings.privacy-policy"]
            SongsUITestSupport.reveal(row, in: app, scrollingUp: true)
            if !largeText {
                SongsUITestSupport.reveal(app.buttons["fst.settings.reset"], in: app, scrollingUp: true)
            }
            XCTAssertTrue(row.isHittable)
            XCTAssertEqual(row.label, title)
            XCTAssertGreaterThanOrEqual(row.frame.height, 44)
            if !largeText {
                XCTAssertFalse(app.buttons["fst.settings.licenses"].exists,
                               "Settings hides Third-Party Licenses when the build uses none")
                XCTAssertLessThanOrEqual(row.frame.height, 62, "No extra padding around the two-line description")
                let reset = app.buttons["fst.settings.reset"]
                XCTAssertEqual(reset.label, "Reset App Settings")
                XCTAssertLessThan(row.frame.maxY, reset.frame.minY)
                XCTAssertEqual(reset.frame.height, 46.33, accuracy: 0.75, "Match the reference's prominent button")
            }
            let reading = RecognizedText.recognize(row, label: "\(title) \(description)", frame: row.frame)
            XCTAssertTrue(RecognizedText.showsWhole("\(title) \(description)", in: reading.text),
                          reading.text ?? "Missing painted text")
            SongsUITestSupport.record(app, name: largeText ? "settings-link-rows-ax5" : "settings-link-rows")
            return try XCTUnwrap(reading.lineHeight)
        }

        let regular = try read(largeText: false)
        let large = try read(largeText: true)
        XCTAssertGreaterThanOrEqual(large / regular, RecognizedText.minimumGrowth)
    }
    #endif

    // MARK: - First Run replay

    /// Show on a First Run Guides row opens that page's guide with page dots, Next and
    /// Close; Next moves to a second page with Back; Done on the last page closes it.
    @MainActor
    func testFirstRunReplayFromSettings() throws {
        let app = launch(topic: "firstRun")
        let show = app.buttons["fst.settings.first-run.shop"]
        XCTAssertTrue(show.waitForExistence(timeout: 20))
        SongsUITestSupport.reveal(show, in: app, scrollingUp: false)
        XCTAssertEqual(show.label, "Show Item Shop guide")
        #if FST_UIKIT_PORT
        let frame = show.frame
        XCTAssertGreaterThanOrEqual(frame.height, 44)
        XCTAssertEqual(frame.width, 75, accuracy: 1)
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let pixels = try XCTUnwrap(ButtonFillPixels(image: image, pointWidth: app.windows.firstMatch.frame.width))
        let bands: [(CGFloat, ClosedRange<Double>)] = [(2, 0...0.05), (8, 0.95...1)]
        for (offset, expected) in bands {
            let band = CGRect(x: frame.midX - 4, y: frame.minY + offset, width: 8, height: 2)
            let blue = try XCTUnwrap(pixels.fraction(in: band, matching: ButtonFillPixels.accentBlue))
            XCTAssertTrue(expected.contains(blue), "Guide fill at vertical offset \(offset): \(blue)")
        }
        show.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.07)).tap()
        #else
        show.tap()
        #endif
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 15))
        let dots = element(app, "fst.first-run.dots")
        XCTAssertTrue(dots.exists)
        XCTAssertTrue((dots.value as? String ?? "").hasPrefix("1 of "), "Dots read the first page")
        XCTAssertFalse(app.buttons["fst.first-run.skip"].exists)
        #if FST_UIKIT_PORT
        let previous = app.buttons["fst.first-run.back"]
        XCTAssertTrue(previous.exists)
        XCTAssertFalse(previous.isEnabled, "Previous is disabled on page zero")
        XCTAssertEqual(previous.label, "Previous")
        #else
        XCTAssertFalse(app.buttons["fst.first-run.back"].exists)
        #endif
        next.tap()
        XCTAssertTrue(app.buttons["fst.first-run.back"].waitForExistence(timeout: 10))
        SongsUITestSupport.record(app, name: "first-run-replay-second-page")
        app.buttons["fst.first-run.close"].tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: next)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed)
    }

    #if FST_UIKIT_PORT
    /// The compact Show fill grows with its label at AX5 without clipping its text.
    @MainActor
    func testFirstRunShowButtonGrowsAtLargestText() throws {
        let fixture = ProcessInfo.processInfo.environment["FST_FIXTURE_URL"] ?? "http://127.0.0.1:8765"
        let app = launch(["FST_API_BASE_URL": fixture], largeText: true)
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["fst.settings.topic.appSettings"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["fst.quick-links.open"].exists, "Settings must not offer Quick Links")
        let show = app.buttons["fst.settings.first-run.songs"]
        ShellUITestSupport.openSettingsTopic("firstRun", showing: show, in: app)
        let landed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: show)
        XCTAssertEqual(XCTWaiter.wait(for: [landed], timeout: 10), .completed)
        XCTAssertEqual(show.label, "Show Songs guide")
        XCTAssertGreaterThan(show.frame.height, 60)
        let drawn = RecognizedText.recognize(show, label: "Show", frame: show.frame)
        XCTAssertTrue(RecognizedText.showsWhole("Show", in: drawn.text))
    }
    #endif

    // MARK: - AX5

    /// The empty Licenses note draws in full at standard size and scrolls to the end at AX5.
    @MainActor
    func testLicensesNoteScalesWithoutClipping() throws {
        let standard = try readLicensesNote(largeText: false)
        let largest = try readLicensesNote(largeText: true)
        XCTAssertGreaterThanOrEqual(largest / standard, RecognizedText.minimumGrowth)
    }

    @MainActor
    private func readLicensesNote(largeText: Bool) throws -> CGFloat {
        let app = launch(["FST_DEBUG_ROUTE": "licenses", "FST_DEBUG_STILL_BACKGROUND": "1"], largeText: largeText)
        defer { app.terminate() }
        let note = app.staticTexts["fst.licenses.empty"]
        let end = "This list updates the day one is added."
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        XCTAssertTrue(note.label.hasSuffix(end))
        let firstLine = RecognizedText.recognizeLine("This build", in: note)
        if largeText {
            let scroll = app.scrollViews.containing(.staticText, identifier: note.identifier).firstMatch
            XCTAssertTrue(scroll.exists)
            scroll.swipeUp(velocity: .fast)
        }
        let expected = largeText ? "added." : note.label
        let visible = RecognizedText.recognize(note, label: expected, frame: note.frame)
        XCTAssertTrue(RecognizedText.showsWhole(expected, in: visible.text), "Rendered note: \(visible.text ?? "none")")
        return try XCTUnwrap(firstLine.lineHeight)
    }

    /// At AX5 the page keeps its switches named and large, wraps instead of clipping, and the
    /// Accessibility card passes a scoped accessibility audit.
    @MainActor
    func testSettingsAtAX5PassesAScopedAudit() throws {
        let app = launch(topic: "appSettings", largeText: true)
        let icons = app.switches["fst.settings.show-instrument-icons"]
        XCTAssertTrue(icons.waitForExistence(timeout: 25))
        XCTAssertGreaterThanOrEqual(icons.frame.height, 43.5)
        XCTAssertFalse(icons.label.isEmpty)
        var issues: [String] = []
        try app.performAccessibilityAudit(for: [.elementDetection, .sufficientElementDescription, .hitRegion]) { issue in
            guard issue.element?.identifier == "fst.settings.show-instrument-icons" else { return true }
            issues.append("\(issue.element?.identifier ?? ""): \(issue.compactDescription)")
            return true
        }
        XCTAssertEqual(issues, [])
        SongsUITestSupport.record(app, name: "settings-ax5")
    }

    // MARK: - Notifications

    /// The bell opens Notifications with a profile selected: the sheet has its title and Close,
    /// and shows either rows or the empty state; Close dismisses it.
    @MainActor
    func testNotificationsSheetOpensAndCloses() throws {
        let app = launch(["FST_DEBUG_PROFILE": "fixture-player-1:FixturePlayer", "FST_UI_TEST_CLEAR_PROFILE": "0"])
        XCTAssertTrue(app.buttons["fst.shell.profile"].waitForExistence(timeout: 25))
        ShellUITestSupport.openNotifications(in: app)
        let close = app.buttons["fst.notifications.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["Notifications"].exists || app.staticTexts["Notifications"].exists)
        let content = element(app, "fst.notifications.empty")
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'fst.notifications.row.'"))
        let loaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "count > 0"), object: rows
        )
        _ = XCTWaiter.wait(for: [loaded], timeout: 8)
        XCTAssertTrue(content.exists || rows.count > 0, "Rows or the empty state")
        SongsUITestSupport.record(app, name: "notifications-sheet")
        close.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: close)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed)
    }
}
