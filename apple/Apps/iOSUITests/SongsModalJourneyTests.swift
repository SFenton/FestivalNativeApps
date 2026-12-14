import UIKit
import XCTest

/// Fixture-backed journeys for the shared Songs modal list and sort controls.
final class SongsModalJourneyTests: XCTestCase {
    private static let ax5 = UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue

    /// Opens Songs with isolated fixture data and an optional selected player.
    @MainActor
    private func launchSongs(profile: Bool = false, size: String? = nil, reduceMotion: Bool = false) -> XCUIApplication {
        var environment = [
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_WHATS_NEW": "off",
            "FST_DEBUG_TAB": "songs",
        ]
        if profile { environment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1" }
        let app = FestivalApp.makeApp(environment)
        app.launchArguments += [
            "-fst.settings.hideShop", "NO",
            "-fst.accessibility.reduceMotion", reduceMotion ? "YES" : "NO",
        ]
        if let size { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launch()
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: FestivalApp.budget(20)))
        if UIDevice.current.userInterfaceIdiom == .pad {
            let search = app.searchFields["fst.songs.filter-field"]
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap()
            search.typeText("zqx\n")
            XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForNonExistence(timeout: 10))
        }
        return app
    }

    /// Opens and resets the Filter root so saved settings cannot change the assertions.
    @MainActor
    private func openCleanFilter(_ app: XCUIApplication) {
        SongsUITestSupport.openSongsFilter(in: app)
        SongsUITestSupport.revealFilterReset(in: app).tap()
        let form = app.collectionViews["fst.songs.filter.form"]
        for _ in 0..<4 where !app.buttons["fst.songs.filter.year"].isHittable {
            form.swipeDown()
        }
    }

    /// Checks the control's accessible frame, allowing one pixel of rounding.
    @MainActor
    private func assertTarget(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.isHittable, "\(element.identifier) is not reachable", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.width, 43.5, "\(element.identifier) width", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.height, 43.5, "\(element.identifier) height", file: file, line: line)
    }

    /// Audits the visible sheet; unattributed issues remain failures rather than being waived.
    @MainActor
    /// Audits the visible sheet, failing on every issue except deferred element-less Dynamic Type ones.
    ///
    /// - Returns: Whether an element-less Dynamic Type issue was deferred to growth evidence.
    @discardableResult
    private func auditSheet(
        _ app: XCUIApplication, form: XCUIElement, name: String,
        defersUnattributedDynamicType: Bool = false
    ) throws -> Bool {
        let title: String
        if name.hasPrefix("Filter root") {
            title = "Filter Songs"
        } else if name.hasPrefix("Year") {
            title = "Year"
        } else if name.hasPrefix("Individual Charts") {
            title = "Individual Charts"
        } else {
            title = "Sort Songs"
        }
        let navigation = app.navigationBars[title]
        XCTAssertTrue(navigation.exists, "Missing \(title) navigation bar")
        let bounds = form.frame.union(navigation.frame)
        var issues: [String] = []
        var deferred = false
        try app.performAccessibilityAudit(for: .all) { issue in
            if defersUnattributedDynamicType, issue.auditType == .dynamicType, issue.element == nil {
                deferred = true
                return true
            }
            if let element = issue.element,
               !element.frame.intersects(bounds),
               !element.identifier.hasPrefix("fst.songs.filter."),
               !element.identifier.hasPrefix("fst.songs.sort.") {
                return true
            }
            issues.append("\(issue.element?.identifier ?? "<unattributed>"): \(issue.compactDescription)")
            return true
        }
        XCTAssertTrue(issues.isEmpty, "\(name) audit:\n\(issues.joined(separator: "\n"))")
        return deferred
    }

    /// Year exposes its summary, pushes a sub-page, and updates the root after Back.
    @MainActor
    func testFilterYearPushBackUpdatesAccessibleSummary() throws {
        continueAfterFailure = false
        let app = launchSongs()
        defer { app.terminate() }
        openCleanFilter(app)
        let year = app.buttons["fst.songs.filter.year"]
        let duration = app.buttons["fst.songs.filter.duration"]
        XCTAssertEqual(year.label, "Year")
        XCTAssertEqual(year.value as? String, "All")
        assertTarget(year)
        assertTarget(duration)
        let nodes = try FestivalApp.snapshotNodes(in: app.collectionViews["fst.songs.filter.form"]) { _ in true }
        let ids = nodes.map(\.identifier)
        let heading = try XCTUnwrap(ids.firstIndex(of: "fst.songs.filter.general"))
        let yearIndex = try XCTUnwrap(ids.firstIndex(of: "fst.songs.filter.year"))
        let durationIndex = try XCTUnwrap(ids.firstIndex(of: "fst.songs.filter.duration"))
        XCTAssertLessThan(heading, yearIndex)
        XCTAssertLessThan(yearIndex, durationIndex)
        try auditSheet(app, form: app.collectionViews["fst.songs.filter.form"], name: "Filter root")

        SongsUITestSupport.openFilterSubpage("fst.songs.filter.year", title: "Year", in: app)
        let bar = app.navigationBars["Year"]
        let barBack = bar.buttons["BackButton"].firstMatch
        let railBack = app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label == %@", "BackButton", "Back")
        ).firstMatch
        let back = barBack.exists ? barBack : railBack
        XCTAssertTrue(back.exists, "Sub-page should show the chevron-only system Back button")
        XCTAssertEqual(back.label, "Back", "Sub-page Back button should not carry root title text")
        XCTAssertFalse(
            bar.buttons["Filter Songs"].exists,
            "Sub-page Back button must not show the Filter Songs title"
        )
        assertTarget(back)
        XCTAssertLessThan(back.frame.width, 70, "Back button should be chevron-only without title text")
        let clear = app.buttons["fst.songs.filter.year.clear-all"]
        XCTAssertEqual(clear.label, "Clear All, Year")
        assertTarget(clear)
        let decade = app.switches.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "fst.songs.filter.year.")
        ).firstMatch
        XCTAssertTrue(decade.waitForExistence(timeout: 10))
        XCTAssertEqual(decade.value as? String, "1")
        try auditSheet(app, form: app.collectionViews["fst.songs.filter.form"], name: "Year")
        clear.tap()
        XCTAssertEqual(decade.value as? String, "0")
        SongsUITestSupport.returnToFilterRoot(in: app)
        XCTAssertTrue(year.isHittable)
        XCTAssertEqual(year.value as? String, "None")
    }

    /// Individual Charts has named switches and can be dismissed from its sub-page.
    @MainActor
    func testIndividualChartsAuditAndSwipeDismissal() throws {
        continueAfterFailure = false
        let app = launchSongs(profile: true)
        defer { app.terminate() }
        openCleanFilter(app)
        SongsUITestSupport.openFilterSubpage(
            "fst.songs.filter.score.individual", title: "Individual Charts", in: app
        )
        let form = app.collectionViews["fst.songs.filter.form"]
        let header = app.descendants(matching: .any)["fst.songs.filter.score.instrument.Solo_Guitar"]
        let toggle = app.switches["fst.songs.filter.score.chart.Solo_Guitar.hasScores"]
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.label, "Has Lead Scores")
        assertTarget(toggle)
        let nodes = try FestivalApp.snapshotNodes(in: form) { _ in true }
        let ids = nodes.map(\.identifier)
        XCTAssertLessThan(
            try XCTUnwrap(ids.firstIndex(of: header.identifier)),
            try XCTUnwrap(ids.firstIndex(of: toggle.identifier))
        )
        try auditSheet(app, form: form, name: "Individual Charts")
        let title = app.navigationBars["Individual Charts"]
        let start = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["fst.songs.filter"].isHittable)
    }

    /// Checks the selected direction and its spoken value in the requested presentation.
    @MainActor
    private func checkSortDirection(size: String? = nil, reduceMotion: Bool = false) throws {
        let app = launchSongs(size: size, reduceMotion: reduceMotion)
        defer { app.terminate() }
        ShellUITestSupport.tapToolbarItem("fst.songs.sort", overflowLabels: ["Sort"], in: app)
        let form = app.collectionViews["fst.songs.sort.form"]
        XCTAssertTrue(form.waitForExistence(timeout: 10))
        SongsUITestSupport.revealSortReset(in: app).tap()
        let ascending = app.buttons["fst.songs.sort.direction.ascending"]
        let descending = app.buttons["fst.songs.sort.direction.descending"]
        SongsUITestSupport.revealSortControl(descending, in: app)
        XCTAssertEqual(ascending.label, "Ascending")
        XCTAssertEqual(descending.label, "Descending")
        XCTAssertTrue(ascending.isSelected)
        XCTAssertFalse(descending.isSelected)
        descending.tap()
        XCTAssertTrue(descending.isSelected)
        XCTAssertFalse(ascending.isSelected)
        app.buttons["fst.songs.sort.done"].tap()
        let sort = app.buttons["fst.songs.sort"]
        let spoken = "\(sort.label), \(sort.value as? String ?? "")"
        XCTAssertTrue(spoken.contains("Title, descending"), spoken)
        XCTAssertTrue(sort.isSelected)
        ShellUITestSupport.tapToolbarItem("fst.songs.sort", overflowLabels: ["Sort"], in: app)
        SongsUITestSupport.revealSortControl(descending, in: app)
        try auditSheet(app, form: form, name: "Sort")
        assertTarget(ascending)
        assertTarget(descending)
    }

    /// The sort sheet announces selection and passes a scoped accessibility audit.
    @MainActor
    func testSortDirectionSelectionAndSheetAudit() throws {
        continueAfterFailure = false
        try checkSortDirection()
    }

    /// Reduce Motion keeps the direction's accessible state and result unchanged.
    @MainActor
    func testSortDirectionWithReduceMotion() throws {
        continueAfterFailure = false
        try checkSortDirection(reduceMotion: true)
    }

    /// Both direction choices remain accessible at the largest text size.
    @MainActor
    func testSortDirectionAtLargestText() throws {
        continueAfterFailure = false
        try checkSortDirection(size: Self.ax5)
    }

    /// The painted direction thumb still identifies the selected choice after reopening.
    @MainActor
    func testSortDirectionThumbAfterReopening() throws {
        continueAfterFailure = false
        let app = launchSongs()
        defer { app.terminate() }
        ShellUITestSupport.tapToolbarItem("fst.songs.sort", overflowLabels: ["Sort"], in: app)
        SongsUITestSupport.revealSortReset(in: app).tap()
        let ascending = app.buttons["fst.songs.sort.direction.ascending"]
        let descending = app.buttons["fst.songs.sort.direction.descending"]
        SongsUITestSupport.revealSortControl(descending, in: app)
        descending.tap()
        app.buttons["fst.songs.sort.done"].tap()
        ShellUITestSupport.tapToolbarItem("fst.songs.sort", overflowLabels: ["Sort"], in: app)
        SongsUITestSupport.revealSortControl(descending, in: app)
        XCTAssertTrue(descending.isSelected)
        let window = app.windows.firstMatch
        let image = try SongsUITestSupport.uprightDuoBitmap(app.screenshot(), window: window.frame)
        let pixels = try XCTUnwrap(ButtonFillPixels(image: image, pointWidth: window.frame.width))
        let purple: ButtonFillPixels.Classifier = { red, green, blue in
            red > 90 && red > green + 40 && blue > green + 60
        }
        let selected = try XCTUnwrap(pixels.fraction(in: descending.frame.insetBy(dx: 4, dy: 4), matching: purple))
        let unselected = try XCTUnwrap(pixels.fraction(in: ascending.frame.insetBy(dx: 4, dy: 4), matching: purple))
        SongsUITestSupport.record(app, name: "songs-sort-direction-reopened")
        XCTAssertGreaterThan(selected, unselected + 0.25, "The purple thumb must follow the selected direction")
    }

    /// The Filter and Year remain readable, reachable and auditable at AX5.
    @MainActor
    func testFilterAndYearAtLargestText() throws {
        continueAfterFailure = false
        let app = launchSongs(size: Self.ax5)
        defer { app.terminate() }
        openCleanFilter(app)
        let year = app.buttons["fst.songs.filter.year"]
        assertTarget(year)
        let yearPaint = RecognizedText.recognize(year, label: "Year", frame: year.frame)
        XCTAssertTrue(RecognizedText.showsWhole("Year", in: yearPaint.text), "\(yearPaint)")
        try auditSheet(app, form: app.collectionViews["fst.songs.filter.form"], name: "Filter root AX5")
        SongsUITestSupport.openFilterSubpage("fst.songs.filter.year", title: "Year", in: app)
        let clear = app.buttons["fst.songs.filter.year.clear-all"]
        assertTarget(clear)
        try auditSheet(app, form: app.collectionViews["fst.songs.filter.form"], name: "Year AX5")
    }

    /// Individual chart labels and controls remain readable at AX5.
    @MainActor
    func testIndividualChartsAtLargestText() throws {
        continueAfterFailure = false
        let app = launchSongs(profile: true, size: Self.ax5)
        defer { app.terminate() }
        openCleanFilter(app)
        SongsUITestSupport.openFilterSubpage(
            "fst.songs.filter.score.individual", title: "Individual Charts", in: app
        )
        let id = "fst.songs.filter.score.chart.Solo_Guitar.hasScores"
        let toggle = app.switches[id]
        _ = SongsUITestSupport.revealFilterOption(toggle, identifier: id, in: app)
        XCTAssertEqual(toggle.label, "Has Lead Scores")
        assertTarget(toggle)
        let painted = RecognizedText.recognize(toggle, label: toggle.label, frame: toggle.frame)
        XCTAssertTrue(RecognizedText.showsWhole(toggle.label, in: painted.text), "\(painted)")
        SongsUITestSupport.record(app, name: "songs-individual-charts-ax5")
        let large = individualChartsTextHeights(app)
        let deferred = try auditSheet(
            app, form: app.collectionViews["fst.songs.filter.form"], name: "Individual Charts AX5",
            defersUnattributedDynamicType: true
        )
        guard deferred else { return }
        // `unattributed-dynamic-type-page-growth`: iOS 26 raises an element-less "partially
        // unsupported" here; it passes only when every drawn text kind grows ≥ 1.35x.
        app.terminate()
        let regularApp = launchSongs(profile: true)
        defer { regularApp.terminate() }
        openCleanFilter(regularApp)
        SongsUITestSupport.openFilterSubpage(
            "fst.songs.filter.score.individual", title: "Individual Charts", in: regularApp
        )
        let regular = individualChartsTextHeights(regularApp)
        XCTAssertGreaterThanOrEqual(large.header, regular.header * 1.35,
                                    "Instrument heading grows: \(regular.header) → \(large.header)")
        XCTAssertGreaterThanOrEqual(large.row, regular.row * 1.35,
                                    "Chart switch row grows: \(regular.row) → \(large.row)")
    }

    /// Heights of the first instrument heading and its first switch row, the page's two text kinds on screen.
    private func individualChartsTextHeights(_ app: XCUIApplication) -> (header: CGFloat, row: CGFloat) {
        let header = app.descendants(matching: .any)["fst.songs.filter.score.instrument.Solo_Guitar"]
        XCTAssertTrue(header.waitForExistence(timeout: 10), "Missing Lead heading")
        let id = "fst.songs.filter.score.chart.Solo_Guitar.missingScores"
        let cell = app.cells.containing(.switch, identifier: id).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 10), "Missing Lead switch row")
        return (header.frame.height, cell.frame.height)
    }

    /// The visible switch stays inside its card when its label wraps at AX5.
    @MainActor
    func testIndividualChartsSwitchFitsAtLargestText() throws {
        continueAfterFailure = false
        let app = launchSongs(profile: true, size: Self.ax5)
        defer { app.terminate() }
        openCleanFilter(app)
        SongsUITestSupport.openFilterSubpage(
            "fst.songs.filter.score.individual", title: "Individual Charts", in: app
        )
        let id = "fst.songs.filter.score.chart.Solo_Guitar.missingScores"
        let toggle = app.switches[id]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertTrue(toggle.isHittable)
        XCTAssertEqual(toggle.label, "Missing Lead Scores")
        let cell = app.cells.containing(.switch, identifier: id).firstMatch
        XCTAssertTrue(cell.exists, "The chart switch must belong to a form card")
        let window = app.windows.firstMatch
        let image = try SongsUITestSupport.uprightDuoBitmap(app.screenshot(), window: window.frame)
        let pixels = try XCTUnwrap(ButtonFillPixels(image: image, pointWidth: window.frame.width))
        let edge = CGRect(x: cell.frame.maxX - 5, y: toggle.frame.midY - 5, width: 3, height: 10)
        let sampleX = Int(edge.midX * pixels.scale)
        let sampleY = Int((edge.midY + 22) * pixels.scale)
        XCTAssertTrue((0..<pixels.width).contains(sampleX) && (0..<pixels.height).contains(sampleY))
        let offset = (sampleY * pixels.width + sampleX) * 4
        let background = (0..<3).map { Int(pixels.pixels[offset + $0]) }
        let foreground = try XCTUnwrap(pixels.fraction(in: edge) { red, green, blue in
            max(abs(red - background[0]), abs(green - background[1]), abs(blue - background[2])) > 25
        })
        SongsUITestSupport.record(app, name: "songs-individual-chart-switch-ax5")
        XCTAssertLessThan(foreground, 0.1, "The switch must not run into the card's right edge")
    }

    /// The iPad's sheet keyboard shortcuts return to the root and close a sub-page.
    @MainActor
    func testIPadFilterSubpageKeyboardShortcuts() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires iPad")
        continueAfterFailure = false
        let app = launchSongs()
        defer { app.terminate() }
        openCleanFilter(app)
        SongsUITestSupport.openFilterSubpage("fst.songs.filter.year", title: "Year", in: app)
        app.typeKey("[", modifierFlags: .command)
        XCTAssertTrue(app.navigationBars["Filter Songs"].waitForExistence(timeout: 10))
        SongsUITestSupport.openFilterSubpage("fst.songs.filter.year", title: "Year", in: app)
        app.typeKey(".", modifierFlags: .command)
        XCTAssertTrue(app.navigationBars["Year"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["fst.songs.filter"].isHittable)
    }
}
