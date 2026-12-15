import Foundation
import XCTest

/// Cross-device assertions for the Debug `FST_DEBUG_LAYOUT_PARITY=1` snapshot.
final class LayoutParityJourneyTests: XCTestCase {
    private struct Snapshot: Decodable {
        struct Window: Decodable {
            let width: Double
            let height: Double
            let orientation: String
            let widthClass: String
            let heightClass: String
            let pose: String
        }

        struct Split: Decodable {
            let isSplit: Bool
        }

        struct SafeArea: Decodable {
            let minX: Double
            let maxX: Double
        }

        struct PairedGrid: Decodable {
            let columnCount: Int
            let columnWidths: [Double]
            let gap: Double
            let containerWidth: Double
        }

        let window: Window
        let section: String
        let page: String
        let split: Split
        let safeArea: SafeArea
        let wideColumnsCount: Int
        let activeColumns: Int
        let fullWidthElementIDs: [String]
        let pairedGridMetrics: [PairedGrid]
        let pageToolIDs: [String]
    }

    @MainActor
    func testSongsAndBoardsParity() throws {
        try runGroup(Array(Self.configs[0..<4]))
    }

    @MainActor
    func testNavigationParity() throws {
        try runGroup(Array(Self.configs[4..<8]))
    }

    @MainActor
    func testProfileAndRankingsParity() throws {
        try runGroup(Array(Self.configs[8..<12]))
    }

    @MainActor
    func testRivalsAndStatisticsParity() throws {
        try runGroup(Array(Self.configs[12..<16]))
    }

    @MainActor
    func testBandsAndShopParity() throws {
        try runGroup(Array(Self.configs[16..<20]))
    }

    @MainActor
    func testSongDetailAndSearchParity() throws {
        try runGroup(Array(Self.configs[20..<22]))
    }

    @MainActor
    func testSongDetailDestinationsParity() throws {
        try runGroup(Array(Self.configs[22..<25]))
    }

    private static let configs: [(String, String?, String?)] = [
        ("songs", "songs", nil),
        ("songs-anonymous", "songs", nil),
        ("songs-band", "songs", nil),
        ("leaderboards", "leaderboards", "leaderboards"),
        ("full-rankings", "songs", "fullRankings:Solo_Guitar"),
        ("suggestions", "suggestions", "suggestions"),
        ("settings", "settings", nil),
        ("rivals", "rivals", "rivals"),
        ("rival-detail", "songs", "rivalDetail:f1c749eb07c32578cfa3e59ec38c03a8:song:Solo_Guitar"),
        ("player-profile", "songs", "player:fixture-player-2"),
        ("player-bands", "songs", "playerBands:fixture-player-1"),
        ("band-rankings", "songs", "bandRankings:Band_Duets"),
        ("compete", "compete", "compete"),
        ("all-rivals", "songs", "allRivals:song:Solo_Guitar"),
        ("rivalry", "songs", "rivalry:f1c749eb07c32578cfa3e59ec38c03a8:closest_battles:song:Solo_Guitar"),
        ("statistics", "songs", "statistics"),
        ("band-detail", "songs", "bandRankings:Band_Duets"),
        ("bands", "songs", "bands"),
        ("shop", "songs", "shop"),
        ("shop-grid", "songs", "shop"),
        ("song-detail", "songs", nil),
        ("global-search", "search", nil),
        ("song-leaderboard", "songs", nil),
        ("song-band-leaderboard", "songs", nil),
        ("player-history", "songs", nil),
    ]

    @MainActor
    private func runGroup(_ configs: [(String, String?, String?)]) throws {
        #if !FST_UIKIT_PORT
        throw XCTSkip("The layout parity probe is owned by FestivalMobile")
        #endif
        let device = XCUIDevice.shared
        let originalOrientation = device.orientation
        defer { device.orientation = originalOrientation }
        let isDuo = (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo")
        #if compiler(>=6.4.4) && targetEnvironment(simulator)
        if isDuo {
            guard #available(iOS 27.3, *), let hinge = device.hinge else {
                throw XCTSkip("Duo requires the simulator hinge API")
            }
            let originalAngle = hinge.angle
            defer { hinge.angle = originalAngle }
            hinge.angle = .pi
            try run(configs, isDuo: true)
        } else {
            try run(configs, isDuo: false)
        }
        #else
        try XCTSkipIf(isDuo, "Duo requires the simulator hinge API")
        try run(configs, isDuo: false)
        #endif
    }

    @MainActor
    private func run(_ configs: [(String, String?, String?)], isDuo: Bool) throws {
        for portrait in [true, false] {
            // XCUIDevice's physical orientation is rotated relative to the inner Duo display.
            XCUIDevice.shared.orientation = isDuo
                ? (portrait ? .landscapeLeft : .portrait)
                : (portrait ? .portrait : .landscapeLeft)
            // This simulator's app window uses the 1210 pt framebuffer axis; the
            // nominal iPad screen size is 1194 pt (see design/apple/ipados.md).
            let width = isDuo ? (portrait ? 669.0 : 951.0) : (portrait ? 834.0 : 1210.0)
            let height = isDuo ? (portrait ? 951.0 : 669.0) : (portrait ? 1210.0 : 834.0)
            for (name, tab, route) in configs {
                let app = FestivalApp.makeApp([
                    "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
                    "FST_UI_TEST_CLEAR_PROFILE": "1",
                    "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
                    "FST_DEBUG_TAB": tab ?? "songs",
                    "FST_DEBUG_FIRST_RUN": "off",
                    "FST_DEBUG_WHATS_NEW": "off",
                    "FST_DEBUG_STILL_BACKGROUND": "1",
                    "FST_DEBUG_LAYOUT_PARITY": "1",
                ])
                if name == "songs-anonymous" {
                    app.launchEnvironment.removeValue(forKey: "FST_DEBUG_PROFILE")
                    app.launchEnvironment["FST_DEBUG_ANONYMOUS"] = "1"
                } else if name == "songs-band" {
                    app.launchEnvironment.removeValue(forKey: "FST_DEBUG_PROFILE")
                    app.launchEnvironment["FST_DEBUG_BAND"] =
                        "Band_Duets/fixture-player-1:fixture-player-2/Fixture Band"
                }
                if name == "player-history" {
                    app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-history-multi:Multi History"
                }
                app.launchArguments += ["-fst.shop.viewMode", name == "shop-grid" ? "grid" : "list"]
                if let route { app.launchEnvironment["FST_DEBUG_ROUTE"] = route }
                if ["song-detail", "song-leaderboard", "song-band-leaderboard", "player-history"].contains(name) {
                    app.launchEnvironment["FST_DEBUG_SONG"] = "fixture-pulse"
                    app.launchEnvironment["FST_UI_TEST_RESET_SONG_CARDS"] = "1"
                }
                app.launch()
                defer { app.terminate() }
                if !isDuo {
                    XCTAssertTrue(WindowResize.fill(app), "\(name): unable to fill the iPad display")
                }

                let destinationControls = [
                    "song-leaderboard": ("fst.song-detail.leaderboard.Solo_Guitar", "fst.song-leaderboard.rows"),
                    "song-band-leaderboard": ("fst.song-detail.band-leaderboard.Band_Duets", "fst.song-band-leaderboard.rows"),
                    "player-history": ("fst.song-detail.history.view-all", "fst.history.row.0"),
                ]
                if let (actionID, destinationID) = destinationControls[name] {
                    guard app.descendants(matching: .any)["fst.song-detail.scroll"]
                        .waitForExistence(timeout: FestivalApp.budget(15)) else {
                        XCTFail("\(name): Song Detail did not load")
                        continue
                    }
                    let action = app.descendants(matching: .any)[actionID].firstMatch
                    for _ in 0..<12 where !action.isHittable { app.swipeUp() }
                    guard action.exists && action.isHittable else {
                        XCTFail("\(name): \(actionID) is not reachable")
                        continue
                    }
                    action.tap()
                    guard app.descendants(matching: .any)[destinationID].firstMatch
                        .waitForExistence(timeout: FestivalApp.budget(15)) else {
                        XCTFail("\(name): \(destinationID) did not load")
                        continue
                    }
                }

                if name == "band-detail" {
                    let row = app.buttons["fst.band-rankings.row.fixture-team-1"]
                    XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(15)))
                    if row.isHittable { row.tap() }
                    XCTAssertTrue(
                        app.descendants(matching: .any)["fst.band.members-section"]
                            .waitForExistence(timeout: FestivalApp.budget(15)),
                        "band-detail: populated member section did not load"
                    )
                }
                if name == "global-search" {
                    let field = app.descendants(matching: .any)["fst.global-search.field"]
                    XCTAssertTrue(field.waitForExistence(timeout: FestivalApp.budget(12)))
                    if field.isHittable { field.tap(); field.typeText("Fixture") }
                    XCTAssertTrue(
                        app.buttons.matching(identifier: "fst.global-search.result.song").firstMatch
                            .waitForExistence(timeout: FestivalApp.budget(15)),
                        "global-search: fixture results did not load"
                    )
                }
                let readyIDs: [String: String] = [
                    "leaderboards": "fst.leaderboards.card.Solo_Guitar.view-all",
                    "full-rankings": "fst.rankings.row.fixture-player-1",
                    "band-rankings": "fst.band-rankings.row.fixture-team-1",
                    "player-bands": "fst.player-bands.row.fixture-band-1",
                    "shop": "fst.shop.list",
                    "shop-grid": "fst.shop.list",
                    "song-detail": "fst.song-detail.scroll",
                    "bands": "fst.bands.screen",
                ]
                if name.hasPrefix("songs") {
                    let row = app.buttons.matching(
                        NSPredicate(format: "identifier BEGINSWITH %@", "fst.songs.row.")
                    ).firstMatch
                    XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(15)), "\(name): no Songs row loaded")
                }
                if let readyID = readyIDs[name] {
                    XCTAssertTrue(
                        app.descendants(matching: .any)[readyID].firstMatch
                            .waitForExistence(timeout: FestivalApp.budget(15)),
                        "\(name): \(readyID) did not load"
                    )
                }
                let probe = app.descendants(matching: .any)["fst.debug.layout-parity"]
                XCTAssertTrue(probe.waitForExistence(timeout: FestivalApp.budget(12)), "\(name): probe missing")
                let expectedPages = [
                    "songs": "UKSongsViewController", "songs-anonymous": "UKSongsViewController",
                    "songs-band": "UKSongsViewController", "leaderboards": "UKLeaderboardsViewController",
                    "full-rankings": "UKFullRankingsViewController", "band-rankings": "UKBandRankingsViewController",
                    "compete": "UKCompeteViewController", "rivals": "UKRivalsViewController",
                    "all-rivals": "UKAllRivalsViewController", "rival-detail": "UKRivalDetailViewController",
                    "rivalry": "UKRivalryViewController", "suggestions": "UKSuggestionsViewController",
                    "player-profile": "UKPlayerProfileViewController", "statistics": "UKStatisticsViewController",
                    "band-detail": "UKBandDetailViewController", "player-bands": "UKPlayerBandsViewController",
                    "bands": "UKBandsViewController", "shop": "UKShopViewController",
                    "shop-grid": "UKShopViewController", "global-search": "UKGlobalSearchViewController",
                    "settings": "UKSettingsViewController", "song-detail": "UKSongDetailViewController",
                    "song-leaderboard": "UKSongLeaderboardViewController",
                    "song-band-leaderboard": "UKSongBandLeaderboardViewController",
                    "player-history": "UKPlayerHistoryViewController",
                ]
                let expectedPage = try XCTUnwrap(expectedPages[name], "No expected page for \(name)")
                let predicate = NSPredicate { _, _ in
                    guard let raw = probe.value as? String,
                          let snapshot = try? JSONDecoder().decode(Snapshot.self, from: Data(raw.utf8)) else {
                        return false
                    }
                    return abs(snapshot.window.width - width) < 1
                        && abs(snapshot.window.height - height) < 1
                        && (!isDuo || snapshot.window.pose == "unfolded")
                        && snapshot.page == expectedPage
                }
                let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
                XCTAssertEqual(
                    XCTWaiter.wait(for: [expectation], timeout: 15), .completed,
                    "\(name): expected \(expectedPage), \(width) × \(height), unfolded=\(isDuo); got \(String(describing: probe.value))"
                )
                let raw = try XCTUnwrap(probe.value as? String)
                let snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(raw.utf8))

                let attachment = XCTAttachment(string: raw)
                attachment.name = "layout-parity-\(name)-\(portrait ? "portrait" : "landscape")"
                attachment.lifetime = .keepAlways
                add(attachment)
                let extraControls = name == "global-search"
                    ? ["fst.global-search.field", "fst.global-search.scope"]
                    : name.hasPrefix("songs") ? ["fst.songs.sort", "fst.songs.filter"] : []
                let identifiers = Set(snapshot.fullWidthElementIDs + snapshot.pageToolIDs + extraControls)
                let frames: [[String: Any]] = identifiers.sorted().map { id in
                    let element = app.descendants(matching: .any)[id].firstMatch
                    guard element.exists else { return ["id": id, "accessible": false] }
                    let frame = element.frame
                    return [
                        "id": id, "accessible": true, "hittable": element.isHittable,
                        "minX": frame.minX, "maxX": frame.maxX, "width": frame.width,
                        "minY": frame.minY, "maxY": frame.maxY, "height": frame.height,
                    ]
                }
                let frameData = try JSONSerialization.data(withJSONObject: frames, options: [.sortedKeys])
                let frameAttachment = XCTAttachment(data: frameData, uniformTypeIdentifier: "public.json")
                frameAttachment.name = "layout-parity-frames-\(name)-\(portrait ? "portrait" : "landscape")"
                frameAttachment.lifetime = .keepAlways
                add(frameAttachment)

                let regular = snapshot.window.widthClass == "regular"
                    && snapshot.window.heightClass == "regular"
                    && snapshot.window.width >= 644
                let expected = name == "bands" || snapshot.split.isSplit || !regular ? 1 : 2
                XCTAssertEqual(snapshot.activeColumns, expected, "\(name), \(snapshot.window.orientation)")
                if name == "song-detail" {
                    for id in ["fst.song-detail.hero-title", "fst.song-detail.intensity", "fst.song-detail.history"] {
                        XCTAssertTrue(snapshot.fullWidthElementIDs.contains(id), "\(name): \(id) does not span")
                    }
                }
                let fullWidthRoutes = ["full-rankings", "band-rankings", "all-rivals", "rival-detail",
                                       "rivalry", "song-detail"]
                if fullWidthRoutes.contains(name) {
                    XCTAssertFalse(snapshot.split.isSplit, "\(name), \(snapshot.window.orientation)")
                } else if name == "settings" || destinationControls[name] != nil {
                    XCTAssertEqual(snapshot.split.isSplit, !portrait, "\(name), \(snapshot.window.orientation)")
                }
                let viewport = app.windows.firstMatch.frame
                for id in snapshot.fullWidthElementIDs {
                    let element = app.descendants(matching: .any)[id].firstMatch
                    XCTAssertTrue(element.exists, "\(name): \(id) is not accessible")
                    guard element.exists else { continue }
                    let frame = element.frame
                    // Songs' A-Z section index reserves ~18 pt beyond the 16 pt margin for section headings.
                    let trailingTolerance: CGFloat = id.hasPrefix("fst.songs.section.") ? 40 : 24
                    XCTAssertTrue(frame.intersects(viewport), "\(name): \(id) is offscreen: \(frame)")
                    XCTAssertLessThanOrEqual(frame.minX, viewport.minX + CGFloat(snapshot.safeArea.minX) + 24, "\(name): \(id) leading edge")
                    XCTAssertGreaterThanOrEqual(frame.maxX, viewport.minX + CGFloat(snapshot.safeArea.maxX) - trailingTolerance, "\(name): \(id) trailing edge")
                }
                for id in snapshot.pageToolIDs {
                    let element = app.descendants(matching: .any)[id].firstMatch
                    XCTAssertTrue(element.exists && element.isHittable, "\(name): tool \(id) is not reachable")
                }
                XCTAssertEqual(snapshot.wideColumnsCount, regular ? 2 : 1, "\(name), \(snapshot.window.orientation)")
                XCTAssertFalse(snapshot.page.isEmpty)
                XCTAssertFalse(snapshot.section.isEmpty)
                XCTAssertEqual(Set(snapshot.pageToolIDs).count, snapshot.pageToolIDs.count, "\(name): duplicate tools")
                if isDuo && portrait && name.hasPrefix("songs") {
                    let row = app.descendants(matching: .any)["fst.songs.filter-top-row"].firstMatch
                    let song = app.buttons.matching(
                        NSPredicate(format: "identifier BEGINSWITH %@", "fst.songs.row.")
                    ).firstMatch
                    XCTAssertTrue(row.exists && row.frame.intersects(viewport), "\(name): top filter row missing")
                    if row.exists && song.exists {
                        XCTAssertLessThanOrEqual(row.frame.minX, viewport.minX + CGFloat(snapshot.safeArea.minX) + 24)
                        XCTAssertGreaterThanOrEqual(row.frame.maxX, viewport.minX + CGFloat(snapshot.safeArea.maxX) - 24)
                        XCTAssertLessThanOrEqual(row.frame.maxY, song.frame.minY, "\(name): filter row overlaps Songs")
                    }
                    for id in ["fst.songs.sort", "fst.songs.filter"] {
                        XCTAssertTrue(app.descendants(matching: .any)[id].firstMatch.isHittable, "\(name): \(id) not reachable")
                    }
                }
                for grid in snapshot.pairedGridMetrics {
                    XCTAssertEqual(grid.columnWidths.count, grid.columnCount)
                    XCTAssertGreaterThan(grid.containerWidth, 0)
                    XCTAssertGreaterThanOrEqual(grid.gap, 0)
                    XCTAssertTrue(grid.columnWidths.allSatisfy { $0 > 0 })
                }
            }
        }
    }

    /// The closed Duo must use the compact outer display and a single Songs column.
    @MainActor
    func testFoldedDuoSongsUseOneColumn() throws {
        #if compiler(>=6.4.4) && targetEnvironment(simulator)
        try XCTSkipUnless(
            (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "The folded regression needs an iPhone Duo"
        )
        guard #available(iOS 27.3, *), let hinge = XCUIDevice.shared.hinge else {
            throw XCTSkip("Duo requires the simulator hinge API")
        }
        let device = XCUIDevice.shared
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        device.orientation = .portrait
        hinge.angle = 0
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_ANONYMOUS": "1",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_WHATS_NEW": "off",
            "FST_DEBUG_LAYOUT_PARITY": "1",
        ])
        app.launch()
        defer { app.terminate() }
        let row = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "fst.songs.row.")
        ).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        let probe = app.descendants(matching: .any)["fst.debug.layout-parity"]
        XCTAssertTrue(probe.waitForExistence(timeout: 12))
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            guard let raw = probe.value as? String,
                  let snapshot = try? JSONDecoder().decode(Snapshot.self, from: Data(raw.utf8)) else {
                return false
            }
            return abs(snapshot.window.width - 466) < 1
                && abs(snapshot.window.height - 678) < 1 && snapshot.window.pose == "folded"
        }, "Expected folded 466 × 678: \(String(describing: probe.value))")
        let raw = try XCTUnwrap(probe.value as? String)
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(raw.utf8))
        let attachment = XCTAttachment(string: raw)
        attachment.name = "layout-parity-songs-folded"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(snapshot.activeColumns, 1)
        XCTAssertEqual(snapshot.wideColumnsCount, 1)
        #else
        throw XCTSkip("Duo requires the simulator hinge API")
        #endif
    }
}
