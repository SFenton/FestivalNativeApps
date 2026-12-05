import UIKit
import XCTest

// MARK: - Profile lane (UIKit port)

/// Accessibility checks for the Profile lane's pages (`UKPlayerProfileViewController`,
/// `UKBandsViewController`): identifiers and roles, 44 pt targets, AX5 growth and a scoped
/// audit. The identifiers and traits are the SwiftUI pages' own, so these run unchanged
/// against both apps (`python3 tools/ios_sim.py uitest --app uikit --only UKProfileJourneyTests`).
///
/// Runs against the loopback fixture on port 8765 (Fixture Player 1).
/// HIG Accessibility: "Strive for the platform's recommended minimum control size" (44x44 pt);
/// HIG Typography: "Keep text truncation to a minimum as font size increases".
final class UKProfileJourneyTests: XCTestCase {
    private static let ax5 = UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue
    private static let leadChart = "fst.player.rank-history.Solo_Guitar.chart"

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    // MARK: Helpers

    @MainActor
    private func launch(
        route: String, tab: String = "settings", size: String? = nil, arguments: [String] = [],
        selectedProfile: String? = nil
    ) -> XCUIApplication {
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL, "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_FLAT_BACKDROP": "1", "FST_DEBUG_TAB": tab, "FST_DEBUG_ROUTE": route,
        ])
        if let selectedProfile { app.launchEnvironment["FST_DEBUG_PROFILE"] = selectedProfile }
        app.launchArguments += arguments
        if let size { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launch()
        return app
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < 12 {
            app.swipeUp()
            swipes += 1
        }
    }

    @MainActor
    private func auditProfile(in app: XCUIApplication, prefixes: [String]) throws {
        var issues: [String] = []
        let audit: XCUIAccessibilityAuditType = [.dynamicType, .textClipped, .hitRegion, .sufficientElementDescription]
        let handler: (XCUIAccessibilityAuditIssue) throws -> Bool = { issue in
            guard let element = issue.element, prefixes.contains(where: { element.identifier.hasPrefix($0) }) else { return true }
            issues.append("\(element.identifier) '\(element.label)': \(issue.compactDescription)")
            return true
        }
        do {
            try app.performAccessibilityAudit(for: audit, handler)
        } catch let error as NSError where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
            issues.removeAll()
            try app.performAccessibilityAudit(for: audit, handler)
        }
        XCTAssertEqual(issues, [])
    }

    // MARK: Profile picker

    /// The native AX5 segments respond at either edge of a 44 pt target.
    @MainActor
    func testProfileScopeRespondsAtTouchTargetEdgesAtAX5() {
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL, "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_TAB": "settings", "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off",
        ])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", Self.ax5]
        app.launch()
        defer { app.terminate() }
        let profile = app.buttons["fst.shell.profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: FestivalApp.budget(15)))
        profile.tap()

        let scope = app.segmentedControls["fst.profile.scope"]
        XCTAssertTrue(scope.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertEqual(scope.buttons.allElementsBoundByIndex.map(\.label), ["All", "Players", "Bands"])
        XCTAssertTrue(scope.buttons["All"].isSelected)

        let hint = app.staticTexts["fst.profile.hint"]
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        for (name, offset) in [("Bands", -20.0), ("Players", 20.0)] {
            let segment = scope.buttons[name]
            segment.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: 0, dy: offset)).tap()
            XCTAssertTrue(segment.isSelected, "The \(name) scope missed a tap 20 pt from its center")
            XCTAssertGreaterThanOrEqual(segment.frame.height, 43.5)
            XCTAssertEqual(hint.label, "Enter at least two characters to search for \(name.lowercased()).")
        }
    }

    // MARK: Player profile

    /// The page names its tiles, exposes them as one element each (a button only when it
    /// links), keeps Select at 44 pt and offers the chart as an adjustable element.
    @MainActor
    func testPlayerProfileStructure() throws {
        let app = launch(route: "player:fixture-player-1")
        XCTAssertTrue(SongsUITestSupport.playerPage(in: app).waitForExistence(timeout: FestivalApp.budget(30)))
        SongsUITestSupport.assertPlayerTitle("Fixture Player 1", in: app)
        let songs = app.buttons["fst.player.stat.overview.songs-played"]
        XCTAssertTrue(songs.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertEqual(songs.label, "Songs Played")
        XCTAssertEqual(songs.value as? String, "2")
        XCTAssertEqual(songs.identifier, "fst.player.stat.overview.songs-played")
        XCTAssertGreaterThanOrEqual(songs.frame.height, 43.5)
        let gold = element("fst.player.stat.overview.gold-stars", in: app)
        XCTAssertTrue(gold.exists)
        XCTAssertFalse(app.buttons["fst.player.stat.overview.gold-stars"].exists, "a plain tile is not a button")
        let select = app.buttons.matching(NSPredicate(
            format: "identifier IN %@", ["fst.player.select", "fst.player.select.rail"]
        )).firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertEqual(select.label, "Select Profile")
        let chart = element(Self.leadChart, in: app)
        reveal(chart, in: app)
        XCTAssertTrue(chart.exists, "the Lead rank-history chart")
        XCTAssertEqual(chart.label, "Lead rank history chart")
    }

    #if FST_UIKIT_PORT && compiler(>=6.4.4) && targetEnvironment(simulator)
    /// History stays in the same profile across rotation, but the columns must
    /// fit the chart content and must not pair in the inner portrait window.
    @MainActor
    func testPhysicalDuoProfileHistoryFollowsTheReadableWidth() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SONGS_HINGE_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo with the plain loopback fixture"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        device.orientation = .portrait
        hinge.angle = .pi
        let app = launch(
            route: "player:fixture-player-1", tab: "songs", size: UIContentSizeCategory.large.rawValue,
            selectedProfile: "fixture-player-1:Fixture Player 1"
        )
        defer {
            app.terminate()
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        let window = app.windows.firstMatch
        let lead = element("fst.player.instrument.Solo_Guitar", in: app)
        let bass = element("fst.player.instrument.Solo_Bass", in: app)
        let chart = element(Self.leadChart, in: app)
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
            window.frame.size == CGSize(width: 951, height: 669)
                && abs(hinge.angle - .pi) < 0.05 && chart.exists && lead.exists && bass.exists
        }, "Expected a loaded chart on the physical inner display, got \(window.frame) at \(hinge.angle)")
        let landscapePlotWidth = chart.frame.width
        XCTAssertGreaterThan(bass.frame.minX, lead.frame.maxX)
        XCTAssertEqual(bass.frame.minY, lead.frame.minY, accuracy: 1)
        XCTAssertEqual(chart.label, "Lead rank history chart")
        XCTAssertTrue((chart.value as? String)?.contains("total score") == true)
        let links = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(links.waitForExistence(timeout: 10))
        let back = ShellUITestSupport.backButton(in: app)
        let notifications = app.buttons["fst.shell.notifications"]
        let profile = app.buttons["fst.shell.profile"]
        XCTAssertTrue(back.isHittable, "Profile's native Back is not visible on the display edge")
        XCTAssertTrue(notifications.isHittable && profile.isHittable, "Profile hid an account action")
        XCTAssertLessThan(back.frame.minY, min(notifications.frame.minY, profile.frame.minY),
                          "Back must lead the account and page-action groups")
        XCTAssertLessThan(max(notifications.frame.maxY, profile.frame.maxY), links.frame.minY,
                          "Profile Quick Links must sit below the account group")
        links.tap()
        let leadLink = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label == %@",
            "fst.quick-links.item.rank-history:Solo_Guitar", "Lead Rank History"
        )).firstMatch
        XCTAssertTrue(leadLink.waitForExistence(timeout: 10))
        leadLink.tap()
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) {
            !leadLink.exists && notifications.isHittable && profile.isHittable
        }, "Closing Quick Links must leave both account actions reachable")
        let backPage = app.buttons["fst.player.rank-history.Solo_Guitar.back-page"]
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) { backPage.isHittable && backPage.isEnabled })
        let latest = chart.value as? String
        backPage.tap()
        backPage.tap()
        let older = try XCTUnwrap(chart.value as? String)
        XCTAssertNotEqual(older, latest)
        let firstSnapshot = try XCTUnwrap(older.split(separator: ";").first)
        SongsUITestSupport.record(app, name: "duo-profile-history-landscape")

        device.orientation = .landscapeLeft
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            window.frame.size == CGSize(width: 669, height: 951) && chart.isHittable
        }, "The same chart did not stay reachable after rotating to \(window.frame)")
        SongsUITestSupport.record(app, name: "duo-profile-history-portrait")
        XCTAssertEqual(bass.frame.minX, lead.frame.minX, accuracy: 1)
        XCTAssertEqual(bass.frame.width, lead.frame.width, accuracy: 1)
        XCTAssertGreaterThan(bass.frame.minY, lead.frame.maxY)
        XCTAssertGreaterThan(chart.frame.width, landscapePlotWidth)
        XCTAssertEqual(chart.label, "Lead rank history chart")
        XCTAssertEqual((chart.value as? String)?.split(separator: ";").first, firstSnapshot)
    }

    /// At the same physical book width, scaled chart labels can make a pair unreadable.
    @MainActor
    func testPhysicalDuoProfileHistoryStacksWhenAX5DoesNotFitTheHingeLane() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SONGS_HINGE_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo with the plain loopback fixture"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        device.orientation = .portrait
        hinge.angle = .pi / 2
        for size in [UIContentSizeCategory.large.rawValue, Self.ax5] {
            let app = launch(
                route: "player:fixture-player-2", tab: "songs", size: size,
                arguments: ["-fst.settings.showBass", "NO"]
            )
            defer { app.terminate() }
            let window = app.windows.firstMatch
            let lead = element("fst.player.instrument.Solo_Guitar", in: app)
            let drums = element("fst.player.instrument.Solo_Drums", in: app)
            let drumsChart = element("fst.player.rank-history.Solo_Drums.chart", in: app)
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
                window.frame.size == CGSize(width: 951, height: 669)
                    && abs(hinge.angle - .pi / 2) < 0.05 && drumsChart.exists
            }, "Expected an actual book viewport and a loaded trailing chart")
            if size == Self.ax5 {
                XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 5) {
                    abs(lead.frame.minX - drums.frame.minX) <= 1 && drums.frame.minY > lead.frame.maxY
                }, "Both charts must stack when the trailing chart no longer fits: \(lead.frame), \(drums.frame)")
                XCTAssertTrue(drums.frame.maxX < window.frame.midX || drums.frame.minX > window.frame.midX)
            } else {
                XCTAssertEqual(lead.frame.minY, drums.frame.minY, accuracy: 1)
                XCTAssertLessThan(lead.frame.maxX, window.frame.midX)
                XCTAssertGreaterThan(drums.frame.minX, window.frame.midX)
            }
            let columnX = (drums.frame.midX - window.frame.minX) / window.frame.width
            let start = window.coordinate(withNormalizedOffset: CGVector(dx: columnX, dy: 0.78))
            let end = window.coordinate(withNormalizedOffset: CGVector(dx: columnX, dy: 0.39))
            for _ in 0..<12 {
                if drumsChart.isHittable { break }
                start.press(forDuration: 0, thenDragTo: end)
            }
            XCTAssertTrue(drumsChart.isHittable, "The Drums chart must be reachable in \(size)")
            XCTAssertEqual(drumsChart.label, "Drums rank history chart")
            let value = try XCTUnwrap(drumsChart.value as? String)
            XCTAssertTrue(value.contains("total score"))
            let snapshots = value.split(separator: ";")
            XCTAssertGreaterThanOrEqual(snapshots.count, size == Self.ax5 ? 1 : 2)
            SongsUITestSupport.record(app, name: "duo-profile-history-book-\(size)")
            if size == Self.ax5 {
                let older = app.buttons["fst.player.rank-history.Solo_Drums.back-page"]
                for _ in 0..<4 {
                    if older.isHittable { break }
                    start.press(forDuration: 0, thenDragTo: end)
                }
                XCTAssertTrue(older.isHittable && older.isEnabled)
                XCTAssertEqual(older.label, "Back one page")
                XCTAssertGreaterThanOrEqual(older.frame.width, 43.5)
                XCTAssertGreaterThanOrEqual(older.frame.height, 43.5)
                let axisFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: UITraitCollection(
                    preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge
                ))
                for caption in ["Total Score axis", "Rank axis"] {
                    let axis = app.staticTexts.matching(identifier: caption).allElementsBoundByIndex.first {
                        $0.frame.intersects(drumsChart.frame.insetBy(dx: -100, dy: 0))
                    }
                    XCTAssertGreaterThanOrEqual(try XCTUnwrap(axis).frame.width, ceil(axisFont.lineHeight) - 0.5)
                }
                SongsUITestSupport.record(app, name: "duo-profile-history-book-ax5-pager")
                older.tap()
                XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 5) {
                    guard let updated = drumsChart.value as? String else { return false }
                    return updated.contains("total score") && updated != value
                }, "The stacked chart must still page to an older snapshot")
            }
        }
    }
    #endif

    /// Measures native chart paging separately from the automated profile scroll probe.
    @MainActor
    func testMeasureRankHistoryArrowDraws() throws {
        guard let path = ProcessInfo.processInfo.environment["FST_PERF_PROFILE_PAGER_FILE"] else {
            throw XCTSkip("Pass TEST_RUNNER_FST_PERF_PROFILE_PAGER_FILE to the opt-in selector")
        }
        let output = URL(fileURLWithPath: path)
        try Data().write(to: output)
        func samples() throws -> [Substring] {
            try String(contentsOf: output, encoding: .utf8).split(separator: "\n")
        }
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1", "FST_DEBUG_FLAT_BACKDROP": "1",
            "FST_DEBUG_TAB": "songs", "FST_DEBUG_ROUTE": "player:fixture-player-1",
            "FST_PERF_PROFILE_PAGER_FILE": path,
        ])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
                                "-fst.accessibility.reduceMotion", "NO"]
        app.launch()
        defer { app.terminate() }
        let links = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(links.waitForExistence(timeout: FestivalApp.budget(20)))
        links.tap()
        let lead = app.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label == %@",
            "fst.quick-links.item.rank-history:Solo_Guitar", "Lead Rank History"
        )).firstMatch
        XCTAssertTrue(lead.waitForExistence(timeout: FestivalApp.budget(10)))
        lead.tap()
        let actions = ["back-entry", "forward-entry", "back-page", "forward-page"]
        let buttons = actions.map { app.buttons["fst.player.rank-history.Solo_Guitar.\($0)"] }
        let up = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.81))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.57))
        for _ in 0..<4 where !buttons[0].isHittable { up.press(forDuration: 0, thenDragTo: end) }
        var count = 0
        for _ in 0..<5 {
            for (button, action) in zip(buttons, actions) {
                XCTAssertTrue(button.isHittable && button.isEnabled, "\(action) must be reachable")
                button.tap()
                count += 1
                let expected = count
                XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 5) { (try? samples().count) == expected },
                              "\(action) did not draw and settle")
                let sample = try XCTUnwrap(samples().last)
                let fields = sample.split(separator: "\t")
                XCTAssertEqual(fields.dropFirst(2).first, Substring(action))
                let metrics = try XCTUnwrap(fields.last).split(separator: " ")
                func milliseconds(_ key: String) throws -> Double {
                    let value = try XCTUnwrap(metrics.first { $0.hasPrefix(key + "=") })
                    return try XCTUnwrap(Double(value.dropFirst(key.count + 1)))
                }
                let firstDraw = try milliseconds("first_draw_ms")
                let settledDraw = try milliseconds("settled_draw_ms")
                XCTAssertGreaterThan(firstDraw, 0)
                XCTAssertGreaterThan(settledDraw, firstDraw, "The animated probe must see an intermediate frame")
            }
        }
    }

    /// Short ticks leave room for the bars at standard size. The gutters grow with text
    /// without losing the adjustable chart or the separate axis summaries.
    @MainActor
    func testPlayerRankHistoryKeepsReadableAxisGutters() throws {
        var standardWidths: [CGFloat] = []
        var standardDateHeight: CGFloat = 0
        for size in [nil, Self.ax5] {
            let app = launch(route: "player:fixture-player-1", size: size ?? UIContentSizeCategory.large.rawValue)
            let quickLinks = app.buttons["fst.quick-links.open"]
            XCTAssertTrue(quickLinks.waitForExistence(timeout: FestivalApp.budget(20)))
            quickLinks.tap()
            let lead = app.buttons.matching(NSPredicate(
                format: "identifier == %@ OR label == %@",
                "fst.quick-links.item.rank-history:Solo_Guitar", "Lead Rank History"
            )).firstMatch
            XCTAssertTrue(lead.waitForExistence(timeout: FestivalApp.budget(10)))
            lead.tap()
            let chart = element(Self.leadChart, in: app)
            XCTAssertTrue(chart.waitForExistence(timeout: FestivalApp.budget(20)))
            XCTAssertEqual(chart.label, "Lead rank history chart")
            let summary = try XCTUnwrap(chart.value as? String)
            XCTAssertTrue(summary.contains(": Rank ") && summary.contains("total score"))
            XCTAssertGreaterThanOrEqual(chart.frame.width, 44 - 0.5)
            let nodes = ["Total Score scale,", "Rank scale,", "Dates,"].map {
                app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", $0)).firstMatch
            }
            XCTAssertTrue(nodes.allSatisfy(\.exists))
            let widths = nodes.prefix(2).map(\.frame.width)
            let dateHeight = nodes[2].frame.height
            if size == nil {
                XCTAssertEqual(widths[0], 28, accuracy: 1, "Match the Swift Charts score gutter")
                XCTAssertEqual(widths[1], 24, accuracy: 1, "Match the Swift Charts rank gutter")
                XCTAssertEqual(dateHeight, 18, accuracy: 1, "One line of dates, not a reserved 22 pt band")
                XCTAssertEqual(nodes[0].frame.height, 202, accuracy: 1, "No extra space above the plot")
                try assertRankLinePaint(in: chart)
                standardWidths = widths
                standardDateHeight = dateHeight
                let backPage = app.buttons["fst.player.rank-history.Solo_Guitar.back-page"]
                let back = app.buttons["fst.player.rank-history.Solo_Guitar.back-entry"]
                let forward = app.buttons["fst.player.rank-history.Solo_Guitar.forward-entry"]
                let forwardPage = app.buttons["fst.player.rank-history.Solo_Guitar.forward-page"]
                let up = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.81))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.57))
                for _ in 0..<4 where !back.isHittable { up.press(forDuration: 0, thenDragTo: end) }
                XCTAssertTrue(back.isHittable)
                for (button, label) in [
                    (backPage, "Back one page"), (back, "Back one entry"),
                    (forward, "Forward one entry"), (forwardPage, "Forward one page"),
                ] {
                    XCTAssertEqual(button.label, label)
                    XCTAssertEqual(button.frame.width, 44, accuracy: 0.5)
                    XCTAssertGreaterThanOrEqual(button.frame.height, 43.5)
                }
                XCTAssertFalse(forward.isEnabled)
                let disabledPlate = try pagerPlateRed(forward)
                back.tap()
                XCTAssertNotEqual(chart.value as? String, summary)
                XCTAssertTrue(forward.isEnabled)
                let enabledPlate = try pagerPlateRed(forward)
                XCTAssertGreaterThan(enabledPlate - disabledPlate, 6, "The same plate dims only while disabled")
                forward.tap()
                XCTAssertEqual(chart.value as? String, summary)
                XCTAssertFalse(forward.isEnabled)
                XCTAssertEqual(try pagerPlateRed(forward), disabledPlate, accuracy: 1.5)
            } else {
                XCTAssertEqual(standardWidths.count, widths.count)
                for (standard, scaled) in zip(standardWidths, widths) { XCTAssertGreaterThan(scaled, standard) }
                XCTAssertGreaterThan(dateHeight, standardDateHeight, "The whole date line fits at AX5")
            }
            app.terminate()
        }
    }

    /// Samples the plate above the glyph, inside the rim.
    @MainActor
    private func pagerPlateRed(_ button: XCUIElement) throws -> Double {
        let image = button.screenshot().image
        let bitmap = try XCTUnwrap(ButtonFillPixels(image: XCTUnwrap(image.cgImage), pointWidth: button.frame.width))
        let x = bitmap.width / 2, y = bitmap.height / 4
        let red = (y - 2...y + 2).flatMap { row in
            (x - 2...x + 2).map { Int(bitmap.pixels[(row * bitmap.width + $0) * 4]) }
        }
        return Double(red.reduce(0, +)) / Double(red.count)
    }

    /// The green fixture bars tint the line beneath them; dots stay blue above the bars.
    @MainActor
    private func assertRankLinePaint(in chart: XCUIElement) throws {
        let screenshot = chart.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "Rank History overlap"
        attachment.lifetime = .keepAlways
        add(attachment)
        let image = screenshot.image
        let bitmap = try XCTUnwrap(ButtonFillPixels(image: XCTUnwrap(image.cgImage), pointWidth: image.size.width))
        let area = CGRect(origin: .zero, size: image.size)
        let overlap = try XCTUnwrap(bitmap.fraction(in: area) { r, g, b in
            r <= 65 && (176...200).contains(g) && (125...160).contains(b) && b - r >= 74
        })
        XCTAssertGreaterThan(overlap, 0.0002, "The rank line should show through the green bars, not over them")
        let opaqueRank = try XCTUnwrap(bitmap.fraction(in: area) { r, g, b in
            (68...84).contains(r) && (117...133).contains(g) && b >= 247
        })
        XCTAssertGreaterThan(opaqueRank, 0, "The rank chart keeps opaque blue marks")
    }

    /// At AX5 the tiles grow, stay at least 44 pt and the scoped audit finds nothing.
    @MainActor
    func testPlayerProfileAtAX5() throws {
        let app = launch(route: "player:fixture-player-1", size: Self.ax5)
        XCTAssertTrue(SongsUITestSupport.playerPage(in: app).waitForExistence(timeout: FestivalApp.budget(30)))
        let songs = app.buttons["fst.player.stat.overview.songs-played"]
        XCTAssertTrue(songs.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertGreaterThanOrEqual(songs.frame.height, 44 - 0.5)
        XCTAssertGreaterThan(songs.frame.height, 80, "the tile grows with the text: \(songs.frame)")
        XCTAssertTrue(songs.isHittable)
        try auditProfile(in: app, prefixes: ["fst.player.stat", "fst.player.overview"])
    }

    // MARK: Bands

    /// The Bands page reads one 44 pt button per size, and its row padding opens the board.
    @MainActor
    func testBandsPageRowsAndTargets() throws {
        let app = launch(route: "bands", tab: "songs")
        XCTAssertTrue(element("fst.bands.screen", in: app).waitForExistence(timeout: FestivalApp.budget(20)))
        let duos = app.buttons["fst.bands.rankings.Band_Duets"]
        XCTAssertTrue(duos.waitForExistence(timeout: FestivalApp.budget(10)))
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.bands.rankings."))
            .allElementsBoundByIndex
        XCTAssertEqual(rows.map(\.label), ["Duos", "Trios", "Quads"])
        for row in rows {
            XCTAssertGreaterThanOrEqual(row.frame.height, 43.5, row.label)
        }
        XCTAssertTrue(app.staticTexts["To find a band by a member's name, use Search."].exists)
        duos.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.06)).tap()
        XCTAssertTrue(app.buttons["fst.band-rankings.row.fixture-team-1"].waitForExistence(timeout: 15))
    }

    @MainActor
    func testBandsPageAtAX5() throws {
        let app = launch(route: "bands", tab: "songs", size: Self.ax5)
        let duos = app.buttons["fst.bands.rankings.Band_Duets"]
        XCTAssertTrue(duos.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertGreaterThanOrEqual(duos.frame.height, 44 - 0.5)
        try auditProfile(in: app, prefixes: ["fst.bands"])
    }
}
