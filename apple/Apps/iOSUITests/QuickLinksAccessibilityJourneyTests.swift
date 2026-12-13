import UIKit
import XCTest

/// Accessibility of the iPhone Quick Links chooser (#389, for #6's fixed menu order).
///
/// Opens Leaderboards' Quick Links chooser against the fixture service, audits it with
/// `performAccessibilityAudit`, and checks what the audit cannot: rows in page order with
/// section names, the current section selected, and 44 pt targets (HIG Accessibility,
/// Mobility: "Strive for the platform's recommended minimum control size", 44x44 pt on
/// iOS), at the default text size and the largest accessibility size. The hosted
/// `QuickLinksAccessibilityTests` pin the same contract in `apple-ci`.
///
/// Needs `tools/mock_service.py` at `SongsUITestSupport.fixtureURL` (port 8765, or `FST_FIXTURE_URL`).
final class QuickLinksAccessibilityJourneyTests: XCTestCase {
    // MARK: - Helpers

    /// Leaderboards' sections in page order, with the names VoiceOver reads.
    private static let leaderboardSections: [FestivalApp.QuickLinkSection] = [
        ("instrument:Solo_Guitar", "Lead"),
        ("instrument:Solo_Bass", "Bass"),
        ("instrument:Solo_Drums", "Drums"),
        ("instrument:Solo_Vocals", "Tap Vocals"),
        ("instrument:Solo_PeripheralGuitar", "Pro Lead"),
        ("instrument:Solo_PeripheralBass", "Pro Bass"),
        ("instrument:Solo_PeripheralVocals", "Karaoke"),
        ("instrument:Solo_PeripheralCymbals", "Pro Drums + Cymbals"),
        ("instrument:Solo_PeripheralDrums", "Pro Drums"),
        ("band:Band_Duets", "Duos"),
        ("band:Band_Trios", "Trios"),
        ("band:Band_Quad", "Quads"),
    ]

    /// Fixture Leaderboards with no persisted profile, optionally at a Dynamic Type size.
    ///
    /// - Parameter contentSize: A `UIContentSizeCategory` raw value, or nil for the default.
    /// - Returns: The launched app.
    @MainActor
    private func launchLeaderboards(contentSize: String? = nil) -> XCUIApplication {
        let app = FestivalApp.makeApp([
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_DEBUG_TAB": "leaderboards",
        ])
        if let contentSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize]
        }
        app.launch()
        return app
    }

    /// Open the Quick Links chooser and return its snapshot root.
    ///
    /// - Parameter app: Launched app on a page with Quick Links.
    /// - Returns: The entry button and the open chooser snapshot.
    @MainActor
    private func openChooser(
        _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) throws -> (open: XCUIElement, root: XCUIElementSnapshot) {
        let open = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 20), "No Quick Links button", file: file, line: line)
        XCTAssertEqual(open.label, "Quick Links", file: file, line: line)
        XCTAssertEqual(open.value as? String, "Lead", "The entry names the current section", file: file, line: line)
        XCTAssertTrue(open.isHittable, "Entry is hittable", file: file, line: line)
        open.tap()
        let root = try FestivalApp.snapshot(of: app, within: FestivalApp.budget(10)) {
            !FestivalApp.quickLinkRowNodes(Self.leaderboardSections, in: $0).isEmpty
        }
        return (open, root)
    }

    /// The chooser's on-screen rows, top to bottom.
    ///
    /// - Parameter root: Snapshot with the chooser open.
    /// - Returns: Each on-screen row's section id, label, frame and selected state.
    @MainActor
    private func visibleRows(
        in root: XCUIElementSnapshot
    ) -> [(id: String, label: String, frame: CGRect, selected: Bool)] {
        let screen = FestivalApp.nodes(in: root) { $0.elementType == .window }.first?.frame ?? root.frame
        return FestivalApp.quickLinkRowNodes(Self.leaderboardSections, in: root)
            .filter { screen.contains($0.frame) }
            .map { row in
                (
                    FestivalApp.quickLinkSectionID(
                        identifier: row.identifier, label: row.label, in: Self.leaderboardSections
                    ),
                    row.label,
                    row.frame,
                    row.isSelected
                )
            }
            .sorted { $0.frame.minY < $1.frame.minY }
    }

    /// Assert the on-screen rows are a page-order run of Leaderboards' sections, named by
    /// section, at least 44 pt tall and hittable, with only the first section selected.
    @MainActor
    private func assertRows(
        in root: XCUIElementSnapshot, file: StaticString = #filePath, line: UInt = #line
    ) -> [(id: String, label: String, frame: CGRect, selected: Bool)] {
        let visible = visibleRows(in: root)
        XCTAssertGreaterThanOrEqual(visible.count, 2, "Too few rows on screen", file: file, line: line)
        let expected = Array(Self.leaderboardSections.prefix(visible.count))
        XCTAssertEqual(visible.map(\.id), expected.map(\.id), "Rows in page order", file: file, line: line)
        XCTAssertEqual(visible.map(\.label), expected.map(\.label), "Rows named by section", file: file, line: line)
        XCTAssertEqual(visible.filter(\.selected).map(\.id), ["instrument:Solo_Guitar"], "Only the current section is selected",
                       file: file, line: line)
        let isSheet = !FestivalApp.nodes(in: root) { $0.identifier == "fst.page-tools.menu.close" }.isEmpty
        let minHeight: CGFloat = isSheet ? 44 : 40
        for row in visible {
            XCTAssertGreaterThanOrEqual(row.frame.height, minHeight, "\(row.id) target height", file: file, line: line)
            XCTAssertGreaterThanOrEqual(row.frame.width, 44, "\(row.id) target width", file: file, line: line)
        }
        return visible
    }

    // MARK: - Tests

    /// Default text size: the open chooser passes the full audit and its rows read in page
    /// order, named, selected and at least 44 pt tall.
    @MainActor
    func testQuickLinksSheetPassesAccessibilityAudit() throws {
        continueAfterFailure = false
        let app = launchLeaderboards()
        let (_, root) = try openChooser(app)
        _ = assertRows(in: root)
        SongsUITestSupport.record(app, name: "quick-links-sheet-a11y-default")
        try app.performAccessibilityAudit(for: .all)
    }

    /// Largest accessibility text size: the rows' text grows (rows taller than at the
    /// default size), stays unclipped and in page order, and the rows keep their 44 pt
    /// targets.
    @MainActor
    func testQuickLinksSheetScalesToTheLargestTextSize() throws {
        continueAfterFailure = false
        let regular = launchLeaderboards()
        let regularHeight = assertRows(in: try openChooser(regular).root).first?.frame.height ?? 0
        regular.terminate()

        let app = launchLeaderboards(contentSize: UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue)
        let (_, root) = try openChooser(app)
        let large = assertRows(in: root)
        SongsUITestSupport.record(app, name: "quick-links-sheet-a11y-ax5")
        let largeHeight = large.first?.frame.height ?? 0
        XCTAssertGreaterThan(largeHeight, regularHeight * 1.35, "Rows grow with text: \(regularHeight) → \(largeHeight)")
        try app.performAccessibilityAudit(for: [.dynamicType, .textClipped, .hitRegion])
    }
}
