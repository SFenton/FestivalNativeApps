import UIKit
import XCTest

// MARK: - Duo board pager at AX5 (issue #481, for #345)

/// The in-content pager #345 put back under each paged board on the iPhone Duo vertical
/// bar, replacing the rail's First, Previous, Next and Last toolbar items, at the largest
/// accessibility size (AX5) on the Debug `DebugDuoWindow` simulation (as
/// `SongLeaderboardEndJourneyTests`' folded case and `BoardFooterFadeJourneyTests`).
///
/// For Band Rankings (`RankingsFloatingBar`, which shows the pager alone on the vertical
/// bar while the band-size menu moves to the rail) and the song board
/// (`RankingsPagerView`, with `fixture-player-2` selected), folded and unfolded:
///
/// - each pager control is exactly one element, in the board and not in a toolbar,
///   navigation bar or tab bar (no rail copy), with the page laid out for the vertical bar;
/// - the arrows are named buttons with their page-1 states, the badge reads "Page" with
///   "1 of N", and the controls run left to right as 44 pt targets wholly on screen;
/// - the selected player's row is one named, reachable 44 pt button above the pager: pinned
///   only while it takes at most a third of the window, else after the page's rows, where
///   the journey scrolls to it (leaderboard-row R12, #386; as `SongLeaderboardEndJourneyTests`
///   since #620);
/// - VoiceOver reads the rows, then the selected row, then the pager in visual order (fixed:
///   `RankingsPagerView`'s controls were loose among the pinned row, so iOS read the
///   taller AX5 badge before First and, unfolded, the pinned row after the pager);
/// - Band Rankings' band-size menu stays one named rail button ("Band size", "Duos");
/// - the scoped system audit (Dynamic Type, clipped text, hit regions, descriptions)
///   passes for the board's own elements.
///
/// The simulation keeps the real iPhone window, so no hinge crosses the board and the
/// pager stays centred; `FestivalUITests/DuoBoardPagerAccessibilityTests` covers the
/// unfolded move to the screen beside the bar, the press on Next and every Duo pose
/// for names, roles, order and targets.
///
/// Needs `tools/mock_service.py` (`apple-ci` serves it with `--large-catalogue` on the
/// default port 8765; `FST_DUO_PAGER_FIXTURE_URL`, as `TEST_RUNNER_FST_DUO_PAGER_FIXTURE_URL`,
/// points a local run at another port). `apple-ci` runs it on its iPhone simulator
/// (`testing/apple/xcuitest.md#ci-journeys`). Skips off an iPhone, and when the board
/// never loads.
///
/// HIG Designing for iPhone Duo: "Keep controls near the content they affect". HIG
/// Accessibility: iOS default control size 44×44 pt. HIG Typography: "Keep text
/// truncation to a minimum as font size increases".
final class DuoBoardPagerAccessibilityJourneyTests: XCTestCase {
    private static let fixtureService = ProcessInfo.processInfo.environment["FST_DUO_PAGER_FIXTURE_URL"]
        ?? "http://127.0.0.1:8765"
    /// HIG Accessibility: iOS default control size 44×44 pt.
    private static let minimumTarget: CGFloat = 44
    /// The pager's controls after the identifier prefix, in visual and reading order.
    private static let pagerSuffixes = ["page-first", "page-previous", "page-info", "page-next", "page-last"]

    /// A board under test.
    private struct Board {
        /// Identifier prefix of the board's own elements (and its audit scope).
        let prefix: String
        /// Identifier prefix of the board's rows.
        let rowPrefix: String
        /// The selected player's row (pinned, or after the rows under R12), where one shows.
        let footer: String?
        /// The fixture board's page count.
        let totalPages: Int
        /// Launch environment for the board.
        let environment: [String: String]

        /// Band Rankings' Duos board: two bands, one page, no selected player.
        static let bandRankings = Board(
            prefix: "fst.band-rankings.", rowPrefix: "fst.band-rankings.row.", footer: nil, totalPages: 1,
            environment: ["FST_UI_TEST_CLEAR_PROFILE": "1", "FST_DEBUG_ROUTE": "bandRankings:Band_Duets"]
        )

        /// Full Rankings' Lead board on the compact fixture.
        static let fullRankings = Board(
            prefix: "fst.full-rankings.",
            rowPrefix: "fst.rankings.row.",
            footer: nil,
            totalPages: 1,
            environment: [
                "FST_UI_TEST_CLEAR_PROFILE": "1",
                "FST_DEBUG_ROUTE": "fullRankings:Solo_Guitar",
            ]
        )

        /// `fixture-pulse` Lead's song board (26 entries, two pages), `fixture-player-2`
        /// (ranked 2nd) selected: an Open row.
        static let song = Board(
            prefix: "fst.song-leaderboard.", rowPrefix: "fst.song-leaderboard.row.",
            footer: "fst.song-leaderboard.spotlight-open", totalPages: 2,
            environment: [
                "FST_UI_TEST_RESET_SONG_CARDS": "1",
                "FST_DEBUG_SONG": "fixture-pulse",
                "FST_DEBUG_SONG_INSTRUMENT": "Solo_Guitar",
                "FST_DEBUG_PROFILE": "fixture-player-2:Fixture Player 2",
            ]
        )

        func id(_ suffix: String) -> String { prefix + suffix }
    }

    /// The arrows with the word each name carries and whether page 1 of `total` enables it.
    private static func arrows(total: Int) -> [(suffix: String, word: String, enabled: Bool)] {
        [
            ("page-first", "First", false),
            ("page-previous", "Previous", false),
            ("page-next", "Next", total > 1),
            ("page-last", "Last", total > 1),
        ]
    }

    // MARK: - Journeys

    /// Band Rankings on the folded outer display (vertical bar trailing).
    @MainActor
    func testBandRankingsPagerIsAccessibleOnTheDuoFoldedBoardAtAX5() throws {
        try assertPagerOnBoard(.bandRankings, duoWindow: "folded")
    }

    /// Full Rankings shares the Duo Search button's vertical centre and control height.
    @MainActor
    func testFullRankingsPagerCentresOnRailSearch() throws {
        try assertPagerOnBoard(.fullRankings, duoWindow: "folded")
    }

    /// Band Rankings on the unfolded inner display in landscape.
    @MainActor
    func testBandRankingsPagerIsAccessibleOnTheDuoUnfoldedBoardAtAX5() throws {
        try assertPagerOnBoard(.bandRankings, duoWindow: "unfolded-landscape")
    }

    /// The song board, with a selected player's row, on the folded outer display.
    @MainActor
    func testSongBoardPagerIsAccessibleOnTheDuoFoldedBoardAtAX5() throws {
        try assertPagerOnBoard(.song, duoWindow: "folded")
    }

    /// The song board, with a selected player's row, on the unfolded inner display.
    @MainActor
    func testSongBoardPagerIsAccessibleOnTheDuoUnfoldedBoardAtAX5() throws {
        try assertPagerOnBoard(.song, duoWindow: "unfolded-landscape")
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// Only the standalone Duos pager moves across the physical hinge change, not its full-width footer.
    @MainActor
    func testStandaloneDuosPagerFollowsThePhysicalDivide() throws {
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let prefix = "fst.song-band-leaderboard."
        try withPhysicalDuo([
            "FST_DEBUG_SONG": "fixture-pulse",
            "FST_DEBUG_SONG_BAND": "Band_Duets",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
        ]) { app, hinge in
            let jump = app.buttons[prefix + "spotlight-jump"]
            let open = app.buttons[prefix + "spotlight-open"]
            let info = app.descendants(matching: .any)[prefix + "page-info"]
            XCTAssertTrue(jump.waitForExistence(timeout: FestivalApp.budget(15)))
            XCTAssertEqual(jump.label, "Your band's rank, 29th. Jump to your band's position.")
            XCTAssertNil(SplitBandUITestSupport.trailingPane(app))
            let footerFrame = jump.frame
            let flat = try assertPhysicalPager(in: app, prefix: prefix, page: 1, total: 2, rightOf: footerFrame.midX)
            XCTAssertGreaterThan(footerFrame.width, 768)
            XCTAssertLessThan(footerFrame.maxY, info.frame.minY)
            capturePhysicalPager(in: app, phase: "duos-flat-jump")
            XCTAssertEqual(flat, (footerFrame.midX + footerFrame.maxX + 16) / 2, accuracy: 1,
                           "The flat pager should center on the rail-side half of the free space")

            jump.tap()
            XCTAssertTrue(FeedbackJourney.waitUntil { open.exists && info.value as? String == "2 of 2" })
            XCTAssertEqual(open.label, "Your band's rank, 29th. Open band.")
            try assertDuosPageTwo(in: app, footer: open.frame, divide: footerFrame.midX, equalColumns: true)
            let width = app.windows.firstMatch.frame.width
            hinge.angle = .pi / 2
            XCTAssertTrue(FeedbackJourney.waitUntil {
                abs(hinge.angle - .pi / 2) < 0.05 && abs(info.frame.midX - flat) > 10
            }, "The pager must follow the physical book divider without a window resize")
            let book = try assertPhysicalPager(in: app, prefix: prefix, page: 2, total: 2, rightOf: width / 2)
            XCTAssertGreaterThan(book, flat)
            XCTAssertEqual(open.frame.width, footerFrame.width, accuracy: 1, "Only the pager moves, not the footer")
            try assertDuosPageTwo(in: app, footer: open.frame, divide: width / 2, equalColumns: false)
            capturePhysicalPager(in: app, phase: "duos-book-open")

            hinge.angle = .pi
            XCTAssertTrue(FeedbackJourney.waitUntil {
                abs(hinge.angle - .pi) < 0.05 && abs(info.frame.midX - flat) < 1
            })
            _ = try assertPhysicalPager(in: app, prefix: prefix, page: 2, total: 2, rightOf: footerFrame.midX)
            XCTAssertEqual(open.frame, footerFrame)
            capturePhysicalPager(in: app, phase: "duos-flat-open")
        }
    }

    /// Checks that page 2 exposes two complete, row-major pairs within the board margins.
    @MainActor
    private func assertDuosPageTwo(in app: XCUIApplication, footer: CGRect, divide: CGFloat, equalColumns: Bool) throws {
        let prefix = "fst.song-band-leaderboard.row."
        let ids = (26...28).map { "\(prefix)fixture-band-\($0):\($0)" } + ["\(prefix)fixture-band-fixture-player-1:29"]
        XCTAssertTrue(app.buttons[ids[0]].waitForExistence(timeout: FestivalApp.budget(10)))
        let nodes = try FestivalApp.snapshotNodes(in: app) { ids.contains($0.identifier) }
        XCTAssertEqual(nodes.map(\.identifier), ids)
        guard nodes.count == ids.count else { return }
        for (index, node) in nodes.enumerated() {
            let frame = node.frame
            XCTAssertGreaterThan(frame.height, 80, "Duos rows must fit both member lines and their team score")
            XCTAssertGreaterThanOrEqual(frame.minX, footer.minX - 1)
            XCTAssertLessThanOrEqual(frame.maxX, footer.maxX + 1, "A row runs under the rail")
            if index.isMultiple(of: 2) {
                XCTAssertLessThanOrEqual(frame.maxX, divide)
            } else {
                let previous = nodes[index - 1].frame
                XCTAssertGreaterThanOrEqual(frame.minX, divide)
                XCTAssertEqual(frame.minY, previous.minY, accuracy: 1)
                if equalColumns { XCTAssertEqual(frame.width, previous.width, accuracy: 1) }
            }
        }
    }

    /// Band Rankings' separate floating capsule also clears the divide at AX5.
    @MainActor
    func testFloatingBandPagerClearsPhysicalDivideAtAX5() throws {
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        try withPhysicalDuo(
            Board.bandRankings.environment,
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        ) { app, hinge in
            let prefix = Board.bandRankings.prefix
            let info = app.descendants(matching: .any)[prefix + "page-info"]
            XCTAssertTrue(info.waitForExistence(timeout: FestivalApp.budget(15)), "The loaded board must expose its pager")
            let window = app.windows.firstMatch.frame
            let rowIDs = (1...2).map { "\(Board.bandRankings.rowPrefix)fixture-team-\($0)" }
            let rows = try FestivalApp.snapshotNodes(in: app) { rowIDs.contains($0.identifier) }
            XCTAssertEqual(rows.map(\.identifier), rowIDs)
            let left = try XCTUnwrap(rows.first?.frame)
            let right = try XCTUnwrap(rows.last?.frame)
            let divide = (left.maxX + right.minX) / 2
            let flat = try assertPhysicalPager(in: app, prefix: prefix, page: 1, total: 1, rightOf: divide)
            capturePhysicalPager(in: app, phase: "rankings-flat-ax5")
            XCTAssertEqual(flat, (divide + right.maxX + 16) / 2, accuracy: 1,
                           "The floating pager should center on the rail-side half of the free space at AX5")
            hinge.angle = .pi / 2
            XCTAssertTrue(FeedbackJourney.waitUntil {
                abs(hinge.angle - .pi / 2) < 0.05 && info.frame.midX > flat + 10
            })
            _ = try assertPhysicalPager(in: app, prefix: prefix, page: 1, total: 1, rightOf: window.midX)
            capturePhysicalPager(in: app, phase: "rankings-book-ax5")
        }
    }

    /// Opens the lit inner landscape display and restores the original device pose afterward.
    ///
    /// - Parameters:
    ///   - route: Debug launch values for the loopback board.
    ///   - arguments: Additional app launch arguments.
    ///   - body: Assertions performed in the running app without relaunching.
    @available(iOS 27.3, *)
    @MainActor
    private func withPhysicalDuo(
        _ route: [String: String], arguments: [String] = [], body: (XCUIApplication, XCUIHinge) throws -> Void
    ) throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1" && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo with the loopback fixture"
        )
        let origin = SongsUITestSupport.fixtureURL
        let url = try XCTUnwrap(URLComponents(string: origin))
        try XCTSkipUnless(url.scheme == "http" && url.host == "127.0.0.1" && url.port != nil)
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let angle = hinge.angle
        let orientation = device.orientation
        let app = FestivalApp.makeApp(route.merging(["FST_API_BASE_URL": origin]) { _, origin in origin })
        app.launchArguments += arguments + ["-fst.accessibility.reduceMotion", "YES"]
        defer {
            app.terminate()
            device.orientation = orientation
            hinge.angle = angle
        }
        device.orientation = .portrait
        hinge.angle = .pi
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            abs(hinge.angle - .pi) < 0.05 && abs(window.frame.width - 951) < 1 && abs(window.frame.height - 669) < 1
        }, "Expected the physical inner landscape window, got \(window.frame)")
        try body(app, hinge)
    }

    /// Checks the five named targets, their state and reading order on the rail's side.
    ///
    /// - Returns: The adjustable badge's horizontal centre for the next pose comparison.
    @MainActor
    private func assertPhysicalPager(
        in app: XCUIApplication, prefix: String, page: Int, total: Int, rightOf divide: CGFloat
    ) throws -> CGFloat {
        let ids = Self.pagerSuffixes.map { prefix + $0 }
        let nodes = try FestivalApp.snapshotNodes(in: app) { ids.contains($0.identifier) }
        XCTAssertEqual(nodes.map(\.identifier), ids)
        let window = app.windows.firstMatch.frame
        for node in nodes {
            XCTAssertGreaterThan(node.frame.minX, divide, "\(node.identifier) straddles the divide: \(node.frame)")
            XCTAssertTrue(window.contains(node.frame), "\(node.identifier) is off screen")
            XCTAssertGreaterThanOrEqual(node.frame.width, 43.5)
            XCTAssertGreaterThanOrEqual(node.frame.height, 43.5)
        }
        let info = try XCTUnwrap(nodes.first { $0.identifier == prefix + "page-info" })
        XCTAssertEqual(info.label, "Page")
        XCTAssertEqual(info.value as? String, "\(page) of \(total)")
        for (offset, word) in [(0, "First"), (1, "Previous"), (3, "Next"), (4, "Last")] {
            let arrow = app.buttons[ids[offset]]
            XCTAssertTrue(arrow.exists && arrow.label.hasPrefix(word))
            XCTAssertEqual(arrow.isEnabled, offset < 2 ? page > 1 : page < total)
        }
        return info.frame.midX
    }

    /// Records the lit inner framebuffer and the AX hierarchy for the same settled pose.
    @MainActor
    private func capturePhysicalPager(in app: XCUIApplication, phase: String) {
        let screen = XCUIScreen.main.screenshot()
        let size = screen.image.size
        XCTAssertEqual(min(size.width, size.height) / max(size.width, size.height), 669.0 / 951.0, accuracy: 0.002)
        let image = XCTAttachment(screenshot: screen)
        image.name = "board-pager-\(phase)-inner-framebuffer"
        image.lifetime = .keepAlways
        add(image)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "board-pager-\(phase)-accessibility"
        tree.lifetime = .keepAlways
        add(tree)
    }
    #endif

    // MARK: - Assertions

    /// Launch `board` at AX5 in the simulated Duo window and check its pager, selected
    /// row, reading order, rail item and audit.
    ///
    /// - Parameters:
    ///   - board: The board.
    ///   - duoWindow: `DebugDuoWindow` to simulate.
    /// - Throws: A skip off an iPhone or when the board never loads, or a failed requirement.
    @MainActor
    private func assertPagerOnBoard(_ board: Board, duoWindow: String) throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "The Duo window is simulated on an iPhone")
        continueAfterFailure = false
        let (app, window) = try launch(board, duoWindow: duoWindow)
        let context = "\(board.prefix) \(duoWindow) AX5"

        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", board.rowPrefix))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: FestivalApp.budget(10)), "No rows (\(context))")
        let bodyLine = UIFont.preferredFont(
            forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        ).lineHeight
        XCTAssertGreaterThanOrEqual(rows.firstMatch.frame.height, bodyLine, "Row not at AX5 (\(context)): \(rows.firstMatch.frame)")

        // One pager, in the board: no toolbar or navigation-bar copy (the old rail).
        var frames: [CGRect] = []
        for suffix in Self.pagerSuffixes {
            let id = board.id(suffix)
            let matches = app.descendants(matching: .any).matching(identifier: id)
            XCTAssertEqual(matches.count, 1, "\(id) is not exactly one element (\(context))")
            XCTAssertEqual(app.toolbars.descendants(matching: .any).matching(identifier: id).count, 0,
                           "\(id) is in a toolbar (\(context))")
            XCTAssertEqual(app.navigationBars.descendants(matching: .any).matching(identifier: id).count, 0,
                           "\(id) is in a navigation bar (\(context))")
            XCTAssertEqual(app.tabBars.descendants(matching: .any).matching(identifier: id).count, 0,
                           "\(id) is in a tab bar (\(context))")
            let frame = matches.firstMatch.frame
            XCTAssertGreaterThanOrEqual(frame.width, Self.minimumTarget - 0.5, "\(id) target \(frame) (\(context))")
            XCTAssertGreaterThanOrEqual(frame.height, Self.minimumTarget - 0.5, "\(id) target \(frame) (\(context))")
            XCTAssertTrue(window.contains(frame), "\(id) off screen: \(frame) (\(context))")
            if let previous = frames.last {
                XCTAssertGreaterThanOrEqual(frame.minX, previous.maxX - 0.5, "\(id) drawn before its neighbour (\(context))")
            }
            frames.append(frame)
        }
        let search = app.buttons.matching(
            NSPredicate(format: "label == %@", "Search")
        ).firstMatch
        XCTAssertTrue(
            search.waitForExistence(timeout: FestivalApp.budget(10)),
            "The Duo Search button is missing (\(context))"
        )
        for frame in frames {
            XCTAssertEqual(
                frame.midY,
                search.frame.midY,
                accuracy: 1,
                "Pager control is not centred on Search (\(context)): \(frame) vs \(search.frame)"
            )
            XCTAssertEqual(
                frame.height,
                search.frame.height,
                accuracy: 1,
                "Pager control does not match Search's height (\(context)): \(frame) vs \(search.frame)"
            )
        }
        for arrow in Self.arrows(total: board.totalPages) {
            let button = app.buttons[board.id(arrow.suffix)]
            XCTAssertTrue(button.exists, "\(board.id(arrow.suffix)) is not a button (\(context))")
            XCTAssertTrue(button.label.localizedCaseInsensitiveContains(arrow.word),
                          "\(board.id(arrow.suffix)) reads '\(button.label)' (\(context))")
            XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", button.label)).count, 1,
                           "Duplicate spoken pager action '\(button.label)' (\(context))")
            XCTAssertEqual(button.isEnabled, arrow.enabled, "\(board.id(arrow.suffix)) enabled on page 1 (\(context))")
            if arrow.enabled { XCTAssertTrue(button.isHittable, "\(board.id(arrow.suffix)) is not reachable (\(context))") }
        }
        let info = app.descendants(matching: .any)[board.id("page-info")]
        XCTAssertEqual(info.label, "Page", "page badge name (\(context))")
        XCTAssertEqual(info.value as? String, "1 of \(board.totalPages)", "page badge value (\(context))")

        let pagerTop = frames.map(\.minY).min() ?? window.maxY
        if let footerID = board.footer {
            try assertSelectedRow(board, footerID: footerID, rows: rows, pagerTop: pagerTop, in: app, window: window,
                                  context: context)
        }
        if board.prefix == Board.bandRankings.prefix {
            try assertBandSizeRailItem(in: app, pager: frames, context: context)
        }
        try assertReadingOrder(board, in: app, context: context)
        try audit(board, in: app, context: context)
    }

    /// The selected player's row under leaderboard-row R12: it pins until measured, then
    /// stays pinned only if it takes at most a third of the window; otherwise it follows the
    /// page's rows, so the journey flicks to the end of the page to find it. Either way it is
    /// one named, reachable 44 pt button wholly on screen above the pager.
    ///
    /// - Parameters:
    ///   - board: The board.
    ///   - footerID: The selected row's button identifier.
    ///   - rows: The board's rows.
    ///   - pagerTop: Top of the pager's controls.
    ///   - app: The running app.
    ///   - window: The app window's frame.
    ///   - context: Label for failure messages.
    @MainActor
    private func assertSelectedRow(
        _ board: Board, footerID: String, rows: XCUIElementQuery, pagerTop: CGFloat, in app: XCUIApplication,
        window: CGRect, context: String
    ) throws {
        let footer = app.buttons[footerID]
        let unpinned = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in !footer.exists || !footer.isHittable }, object: nil
        )
        let pinned = footer.waitForExistence(timeout: FestivalApp.budget(10))
            && XCTWaiter().wait(for: [unpinned], timeout: FestivalApp.budget(3)) == .timedOut
        if pinned {
            XCTAssertLessThanOrEqual(
                footer.frame.height, window.height / 3,
                "A pinned row covers over a third of the board (R12, \(context)): \(footer.frame)"
            )
        } else {
            // Too tall to pin at AX5, the row follows the page's rows (R12): only the end
            // of the page shows it, after the last row.
            scrollToEndOfPage(rows, above: pagerTop, in: app, window: window)
            XCTAssertTrue(footer.waitForExistence(timeout: FestivalApp.budget(10)),
                          "No selected row after the rows (\(context))")
        }
        let endPagerTop = app.descendants(matching: .any)[board.id("page-first")].frame.minY
        let frame = footer.frame
        XCTAssertFalse(footer.label.isEmpty, "The selected row has no name (\(context))")
        XCTAssertTrue(footer.isHittable, "The selected row is not reachable (\(context)): \(frame)")
        XCTAssertGreaterThanOrEqual(frame.height, Self.minimumTarget - 0.5, "Selected row target \(frame) (\(context))")
        XCTAssertTrue(window.contains(frame), "Selected row off screen: \(frame) (\(context))")
        XCTAssertLessThanOrEqual(frame.maxY, endPagerTop + 0.5, "Selected row under the pager: \(frame) vs \(endPagerTop) (\(context))")
    }

    /// Flick to the end of the page, until two flicks leave the bottom row in place (as
    /// `SongLeaderboardEndJourneyTests`: at AX5 plain drags took dozens of gestures).
    ///
    /// - Parameters:
    ///   - rows: The rows.
    ///   - chromeTop: Top of the pinned chrome: flicks start just above it, inside the rows.
    ///   - app: The running app.
    ///   - window: The app window's frame.
    @MainActor
    private func scrollToEndOfPage(_ rows: XCUIElementQuery, above chromeTop: CGFloat, in app: XCUIApplication, window: CGRect) {
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        let startY = chromeTop - 16
        let distance = min(window.height * 0.3, max(startY - window.minY - 160, 60))
        var lastFrame = CGRect.null
        var unchanged = 0
        for _ in 0..<60 where unchanged < 2 {
            let start = origin.withOffset(CGVector(dx: window.midX - window.minX, dy: startY - window.minY))
            start.press(
                forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)),
                withVelocity: .fast, thenHoldForDuration: 0
            )
            let bottom = rows.allElementsBoundByIndex.map(\.frame).filter { window.intersects($0) }
                .max { $0.maxY < $1.maxY } ?? .null
            unchanged = bottom == lastFrame ? unchanged + 1 : 0
            lastFrame = bottom
        }
    }

    /// Band Rankings' band-size menu: one named rail button, not part of the pager.
    ///
    /// - Parameters:
    ///   - app: The app on Band Rankings.
    ///   - pager: The pager's frames.
    ///   - context: Label for failure messages.
    @MainActor
    private func assertBandSizeRailItem(in app: XCUIApplication, pager: [CGRect], context: String) throws {
        let id = "fst.band-rankings.band-type-menu"
        let span = pager.reduce(pager[0]) { $0.union($1) }
        // The rail's page group may compress into its native representative ("More page
        // actions", page-tools-and-nav-chrome); a phone-sized simulated bar always does.
        let representative = app.buttons["fst.shell.rail.page-actions"]
        if app.descendants(matching: .any).matching(identifier: id).count == 0, representative.exists {
            XCTAssertTrue(representative.isHittable, "More page actions is not reachable (\(context))")
            XCTAssertFalse(span.intersects(representative.frame),
                           "More page actions \(representative.frame) sits in the pager \(span) (\(context))")
            representative.tap()
            // UIKit titles the overflow's submenu with its selection, so the row may read "Duos".
            let entry = app.buttons.matching(NSPredicate(
                format: "label BEGINSWITH %@ OR label == %@", "Band size", "Duos"
            )).firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout: FestivalApp.budget(5)),
                          "More page actions has no band-size menu (\(context))")
            XCTAssertTrue("\(entry.label) \(entry.value as? String ?? "")".contains("Duos"),
                          "band-size menu state reads '\(entry.label)' '\(entry.value ?? "")' (\(context))")
            // Outside the menu, clear of the status bar (a status-bar tap does not dismiss).
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(entry.waitForNonExistence(timeout: FestivalApp.budget(5)),
                          "More page actions stayed open (\(context))")
            return
        }
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: id).count, 1,
                       "the band-size menu is not one element (\(context))")
        let menu = app.buttons[id]
        XCTAssertTrue(menu.exists, "the band-size menu is not a button (\(context))")
        // A bar item's name carries its state in every bar (`festivalBarItemAccessibility`).
        XCTAssertTrue(menu.label.hasPrefix("Band size"), "band-size menu reads '\(menu.label)' (\(context))")
        XCTAssertTrue("\(menu.label) \(menu.value as? String ?? "")".contains("Duos"),
                      "band-size menu state reads '\(menu.label)' '\(menu.value ?? "")' (\(context))")
        XCTAssertTrue(menu.isHittable, "the band-size menu is not reachable (\(context)): \(menu.frame)")
        XCTAssertFalse(span.intersects(menu.frame), "the band-size menu \(menu.frame) sits in the pager \(span) (\(context))")
    }

    /// VoiceOver reaches every realized row, then the selected row, then the pager left to
    /// right (`boardBottomChrome`, leaderboard-row R5 and R12).
    ///
    /// - Parameters:
    ///   - board: The board.
    ///   - app: The running app.
    ///   - context: Label for failure messages.
    /// - Throws: An unavailable accessibility snapshot.
    @MainActor
    private func assertReadingOrder(_ board: Board, in app: XCUIApplication, context: String) throws {
        var identifiers: [String] = []
        var tree: [String] = []
        func walk(_ element: XCUIElementSnapshot) {
            if !element.identifier.isEmpty {
                identifiers.append(element.identifier)
                tree.append("\(identifiers.count - 1) \(element.identifier) \(element.frame)")
            }
            element.children.forEach(walk)
        }
        walk(try app.snapshot())
        let lastRow = try XCTUnwrap(identifiers.lastIndex { $0.hasPrefix(board.rowPrefix) }, "No row in the tree (\(context))")
        let chrome = (board.footer.map { [$0] } ?? []) + Self.pagerSuffixes.map(board.id)
        let positions = try chrome.map { id in
            try XCTUnwrap(identifiers.firstIndex(of: id), "\(id) not in the tree (\(context))")
        }
        XCTAssertTrue(positions.allSatisfy { $0 > lastRow }, "The chrome \(positions) reads before a row \(lastRow) (\(context))")
        XCTAssertEqual(positions, positions.sorted(), "Selected row, then the pager left to right (\(context)): \(chrome)\n\(tree.joined(separator: "\n"))")
    }

    /// The system audit at AX5 for the board's own elements (the shell has its own).
    /// Contrast is left to the hosted checks: rows crossing the bottom fade read below
    /// 4.5:1 by design.
    ///
    /// - Parameters:
    ///   - board: The board.
    ///   - app: The running app.
    ///   - context: Label for failure messages.
    @MainActor
    private func audit(_ board: Board, in app: XCUIApplication, context: String) throws {
        var issues: [String] = []
        try app.performAccessibilityAudit(
            for: [.dynamicType, .textClipped, .hitRegion, .sufficientElementDescription]
        ) { issue in
            let id = issue.element?.identifier ?? ""
            guard id.hasPrefix(board.prefix) else { return true }
            issues.append("\(id) '\(issue.element?.label ?? "")': \(issue.compactDescription)")
            return true
        }
        XCTAssertEqual(issues, [], "Board audit issues (\(context))")
    }

    // MARK: - Launch

    /// Launch `board` at AX5 in the simulated Duo window.
    ///
    /// - Parameters:
    ///   - board: The board.
    ///   - duoWindow: `DebugDuoWindow` to simulate.
    /// - Returns: The app with its pager loaded, and the window's frame.
    /// - Throws: A skip when the board never loads.
    @MainActor
    private func launch(_ board: Board, duoWindow: String) throws -> (XCUIApplication, CGRect) {
        var environment = board.environment
        environment["FST_API_BASE_URL"] = Self.fixtureService
        environment["FST_DEBUG_DUO_WINDOW_REMOTE"] = "1"
        environment["FST_DEBUG_DUO_WINDOW"] = duoWindow
        let app = FestivalApp.makeApp(environment)
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue]
        app.launch()
        guard app.descendants(matching: .any)[board.id("page-info")].waitForExistence(timeout: FestivalApp.budget(20)) else {
            throw XCTSkip("The board never loaded; run tools/mock_service.py on \(Self.fixtureService).")
        }
        let readout = app.staticTexts["fst.shell.debug.duo-window"]
        let reached = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label BEGINSWITH %@", "\(duoWindow) "), object: readout
        )
        XCTAssertEqual(XCTWaiter().wait(for: [reached], timeout: FestivalApp.budget(10)), .completed,
                       "The app never simulated \(duoWindow): \(readout.exists ? readout.label : "no readout")")
        // The pages lay out for the vertical bar (the rail's items, the pager alone in
        // the floating bar); the simulation keeps the system tab bar's drawing.
        XCTAssertTrue(readout.label.contains("chrome=verticalBar"), "Not laid out for the vertical bar: \(readout.label)")
        return (app, app.windows.firstMatch.frame)
    }
}
