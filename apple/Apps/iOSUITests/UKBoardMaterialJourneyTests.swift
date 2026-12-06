import UIKit
import XCTest

/// Paint and accessibility coverage for the UIKit board's row and grouped materials.
final class UKBoardMaterialJourneyTests: XCTestCase {
    private static let ax5 = UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue
    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    private static let lessTransparencyOff = "com.sfenton.festivalscoretracker.test.less-transparency-off"
    private static let lessTransparencyOn = "com.sfenton.festivalscoretracker.test.less-transparency-on"
    #endif

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// The unfolded Duo keeps a painted card while rows scroll and a page swaps.
    @MainActor
    func testUnfoldedDuoPaintSurvivesScrollAndPage() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on the iPhone Duo simulator"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the Duo hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let savedAngle = hinge.angle
        let savedOrientation = device.orientation
        defer {
            device.orientation = savedOrientation
            hinge.angle = savedAngle
        }
        device.orientation = .portrait
        hinge.angle = .pi

        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_DEBUG_ROUTE": "fullRankings:Solo_Guitar",
            "FST_DEBUG_STILL_BACKGROUND": "1",
            "FST_DEBUG_KEEP_FADES": "1",
            "FST_DEBUG_BOARD_MATERIALS": "1",
        ])
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.accessibility.lessTransparency", "NO",
            "-fst.accessibility.moreContrast", "NO",
        ]
        app.launch()
        defer { app.terminate() }

        let collection = app.collectionViews["fst.full-rankings.rows"]
        let first = app.buttons["fst.rankings.row.fixture-player-1"]
        let second = app.buttons["fst.rankings.row.fixture-player-2"]
        XCTAssertTrue(first.waitForExistence(timeout: FestivalApp.budget(20)), "The board's first row did not load")
        XCTAssertTrue(second.waitForExistence(timeout: FestivalApp.budget(8)), "The board's second row did not load")
        XCTAssertEqual(app.windows.firstMatch.frame.size, CGSize(width: 951, height: 669))
        XCTAssertEqual(hinge.angle, .pi, accuracy: 0.05)
        XCTAssertEqual(first.frame.minY, second.frame.minY, accuracy: 1, "wide rows are not paired")
        try assertGroupedMaterialCount(in: app, columns: 2, backdropLayers: 0)
        try assertCardPaint(in: app, row: first, phase: "rest")

        collection.swipeUp()
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 8) { first.isHittable == false },
                      "The board did not scroll")
        let visible = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'fst.rankings.row.'")
        ).firstMatch
        try assertCardPaint(in: app, row: visible, phase: "scrolled")
        try assertGroupedMaterialCount(in: app, columns: 2, backdropLayers: 0)

        let info = app.descendants(matching: .any)["fst.full-rankings.page-info"]
        XCTAssertTrue(info.waitForExistence(timeout: 8))
        let page = app.buttons["fst.full-rankings.page-next"]
        XCTAssertTrue(page.isHittable && page.isEnabled)
        page.tap()
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(12)) {
            (info.value as? String)?.hasPrefix("2 of ") == true
                && app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'fst.rankings.row.'")).firstMatch.isHittable
        }, "Page 2 did not paint")
        try assertCardPaint(
            in: app,
            row: app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'fst.rankings.row.'")).firstMatch,
            phase: "page-2"
        )
        try assertGroupedMaterialCount(in: app, columns: 2, backdropLayers: 0)
    }

    /// The folded cover has one row surface, not twelve row-owned surfaces.
    @MainActor
    func testFoldedDuoKeepsOneMaterialForTheBoard() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on the iPhone Duo simulator"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the Duo hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let savedAngle = hinge.angle
        let savedOrientation = device.orientation
        defer {
            device.orientation = savedOrientation
            hinge.angle = savedAngle
        }
        device.orientation = .portrait
        hinge.angle = 0
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_ROUTE": "fullRankings:Solo_Guitar",
            "FST_DEBUG_STILL_BACKGROUND": "1",
            "FST_DEBUG_BOARD_MATERIALS": "1",
        ])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["fst.rankings.row.fixture-player-1"].waitForExistence(timeout: 20))
        let census = try assertGroupedMaterialCount(in: app, columns: 1, backdropLayers: 0)
        if let path = ProcessInfo.processInfo.environment["FST_BOARD_MATERIAL_CENSUS_FILE"] {
            try Data(census.utf8).write(to: URL(fileURLWithPath: path))
        }
        SongsUITestSupport.record(app, name: "board-material-folded-layer-census")
    }

    /// A mounted board switches to its opaque card after a live in-app Reduce
    /// Transparency change.
    @MainActor
    func testBoardPaintUpdatesAfterLiveTransparency() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on the iPhone Duo simulator"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the Duo hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let savedAngle = hinge.angle
        let savedOrientation = device.orientation
        defer {
            device.orientation = savedOrientation
            hinge.angle = savedAngle
        }
        device.orientation = .portrait
        hinge.angle = .pi
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_ROUTE": "fullRankings:Solo_Guitar",
            "FST_DEBUG_STILL_BACKGROUND": "1",
            "FST_DEBUG_BOARD_MATERIALS": "1",
            "FST_UI_TEST_ACCESSIBILITY_BRIDGE": "1",
        ])
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.accessibility.lessTransparency", "NO",
        ]
        app.launch()
        defer { app.terminate() }
        let collection = app.collectionViews["fst.full-rankings.rows"]
        XCTAssertTrue(collection.waitForExistence(timeout: FestivalApp.budget(20)))
        try assertGroupedMaterialCount(in: app, columns: 2, backdropLayers: 0)
        SongsUITestSupport.record(app, name: "board-material-live-loaded")
        postAccessibilityBridge(Self.lessTransparencyOff)
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        postAccessibilityBridge(Self.lessTransparencyOn)
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        defer { postAccessibilityBridge(Self.lessTransparencyOff) }
        try assertCardPaint(
            in: app,
            row: app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'fst.rankings.row.'")).firstMatch,
            phase: "live-reduce-transparency"
        )
        try assertGroupedMaterialCount(in: app, columns: 2, backdropLayers: 0)
    }
    #endif

    /// At AX5 every board row is still one named button in visual order, grows without
    /// clipping and keeps its 44 pt target.
    @MainActor
    func testFullRankingsMaterialPreservesAccessibilityAtAX5() throws {
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_ROUTE": "fullRankings:Solo_Guitar",
            "FST_DEBUG_STILL_BACKGROUND": "1",
            "FST_DEBUG_KEEP_FADES": "1",
            "FST_DEBUG_BOARD_MATERIALS": "1",
        ])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", Self.ax5]
        app.launch()
        defer { app.terminate() }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'fst.rankings.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: FestivalApp.budget(20)))
        let first = app.buttons["fst.rankings.row.fixture-player-1"]
        let second = app.buttons["fst.rankings.row.fixture-player-2"]
        XCTAssertTrue(first.exists && second.exists)
        try assertGroupedMaterialCount(
            in: app, columns: abs(first.frame.minY - second.frame.minY) < 1 ? 2 : 1,
            backdropLayers: 0
        )
        let window = app.windows.firstMatch.frame
        let visible = rows.allElementsBoundByIndex.filter(\.isHittable)
        XCTAssertGreaterThanOrEqual(visible.count, 2)
        for row in visible {
            XCTAssertFalse(row.label.isEmpty)
            XCTAssertGreaterThanOrEqual(row.frame.width, 43.5)
            XCTAssertGreaterThanOrEqual(row.frame.height, 43.5)
            XCTAssertGreaterThanOrEqual(row.frame.minX, window.minX - 0.5)
            XCTAssertLessThanOrEqual(row.frame.maxX, window.maxX + 0.5)
        }
        let nodes = try FestivalApp.snapshotNodes(in: app) {
            $0.identifier.hasPrefix("fst.rankings.row.")
        }
        for pair in zip(nodes, nodes.dropFirst()) {
            XCTAssertLessThanOrEqual(pair.0.frame.minY, pair.1.frame.minY)
        }
        try app.performAccessibilityAudit(for: [.dynamicType, .textClipped, .hitRegion, .sufficientElementDescription]) { issue in
            guard issue.element?.identifier.hasPrefix("fst.rankings.") == true else { return true }
            return false
        }
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    @MainActor
    private func assertCardPaint(in app: XCUIApplication, row: XCUIElement, phase: String) throws {
        XCTAssertTrue(row.waitForExistence(timeout: 8), "\(phase): row is missing")
        SongsUITestSupport.record(app, name: "board-material-\(phase)")
        let window = app.windows.firstMatch.frame
        let image = try SongsUITestSupport.uprightDuoBitmap(app.screenshot(), window: window)
        let scaleX = CGFloat(image.width) / window.width
        let scaleY = CGFloat(image.height) / window.height
        let sample = CGRect(
            x: max(window.minX, row.frame.minX + 4),
            y: row.frame.midY - 6,
            width: 6,
            height: 12
        )
        let crop = CGRect(
            x: (sample.minX - window.minX) * scaleX,
            y: (sample.minY - window.minY) * scaleY,
            width: sample.width * scaleX,
            height: sample.height * scaleY
        ).integral
        let pixels = try SongsUITestSupport.bitmapPixels(
            XCTUnwrap(image.cropping(to: crop.intersection(
                CGRect(x: 0, y: 0, width: image.width, height: image.height)
            )))
        )
        let variation = pixels.enumerated().filter { $0.offset % 4 != 3 }
            .reduce(0) { max($0, abs(Int($1.element) - Int(pixels[0]))) }
        XCTAssertGreaterThanOrEqual(pixels.count, 24, "\(phase): card sample is empty")
        XCTAssertLessThan(variation, 96, "\(phase): sampled card contains row glyphs rather than surface")
    }
    #endif

    @MainActor
    @discardableResult
    private func assertGroupedMaterialCount(
        in app: XCUIApplication, columns: Int, backdropLayers: Int? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> String {
        let probe = app.descendants(matching: .any)["fst.debug.board-materials"]
        XCTAssertTrue(probe.waitForExistence(timeout: 8), "The board material probe is missing", file: file, line: line)
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 8) {
            let parts = ((probe.value as? String) ?? "").split(separator: "/").compactMap { Int($0) }
            guard parts.count == 4, parts[0] == columns else { return false }
            let expectedMaterials = columns == 1
                ? parts[1] == 1 && parts[2] == 0
                : parts[1] == 0 && parts[2] > 0
            return expectedMaterials && (backdropLayers.map { parts[3] == $0 } ?? true)
        }, "Grouped board material count is \(String(describing: probe.value))", file: file, line: line)
        return try XCTUnwrap(probe.value as? String)
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    @MainActor
    private func postAccessibilityBridge(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(name as CFString), nil, nil, true
        )
    }
    #endif
}
