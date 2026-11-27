#if FST_UIKIT_PORT && compiler(>=6.4.4) && targetEnvironment(simulator)
import UIKit
import XCTest

/// Fixture-only screenshots for the owner-approved no-blur card comparison.
final class CardSurfaceEvidenceJourneyTests: XCTestCase {
    private enum Surface: CaseIterable {
        case songs, profile, instrumentRankings, songDetail, compete, search, settings

        var name: String {
            switch self {
            case .songs: "songs"
            case .profile: "profile"
            case .instrumentRankings: "instrument-rankings"
            case .songDetail: "song-detail"
            case .compete: "compete"
            case .search: "search"
            case .settings: "settings"
            }
        }

        var environment: [String: String] {
            switch self {
            case .songs: ["FST_DEBUG_TAB": "songs"]
            case .profile: ["FST_DEBUG_TAB": "songs", "FST_DEBUG_ROUTE": "player:fixture-player-1"]
            case .instrumentRankings: [
                "FST_DEBUG_TAB": "leaderboards", "FST_DEBUG_ROUTE": "fullRankings:Solo_Guitar",
            ]
            case .songDetail: ["FST_DEBUG_TAB": "songs", "FST_DEBUG_SONG": "fixture-pulse"]
            case .compete: [
                "FST_DEBUG_TAB": "compete",
                "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            ]
            case .search: ["FST_DEBUG_TAB": "search"]
            case .settings: ["FST_DEBUG_TAB": "settings"]
            }
        }
    }

    private enum Arm: Equatable {
        case beforeBlur, afterNoBlur, opaqueNoBlur

        var name: String {
            switch self {
            case .beforeBlur: "before-card-blur"
            case .afterNoBlur: "after-no-blur"
            case .opaqueNoBlur: "after-opaque"
            }
        }
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Capture every page on the Duo cover in the old and shipping material paths.
    @MainActor
    func testFoldedDuoCardEvidence() throws {
        try captureDuo(angle: 0, pose: "duo-folded")
    }

    /// Capture every page on the Duo inner display in both material paths.
    @MainActor
    func testUnfoldedDuoCardEvidence() throws {
        try captureDuo(angle: .pi, pose: "duo-unfolded")
    }

    @MainActor
    private func captureDuo(angle: Double, pose: String) throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_CARD_SURFACE_EVIDENCE"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in for the Duo card evidence batch"
        )
        let output = try XCTUnwrap(environment["FST_CARD_SURFACE_EVIDENCE_DIR"])
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        device.orientation = .portrait
        hinge.angle = angle
        defer {
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }

        for surface in Surface.allCases {
            for arm in [Arm.beforeBlur, .afterNoBlur, .opaqueNoBlur] {
                let app = FestivalApp.makeApp([
                    "FST_API_BASE_URL": "http://127.0.0.1:8765",
                    "FST_UI_TEST_CLEAR_PROFILE": "1",
                    "FST_UI_TEST_RESET_SONG_CARDS": "1",
                    "FST_DEBUG_KEEP_FADES": "0",
                ].merging(surface.environment) { $1 })
                if arm == .beforeBlur {
                    app.launchEnvironment["FST_DEBUG_CARD_BLUR"] = "1"
                }
                if arm == .opaqueNoBlur {
                    app.launchArguments += ["-fst.accessibility.lessTransparency", "YES"]
                }
                app.launch()
                XCTAssertTrue(waitFor(surface, in: app), "\(pose)/\(surface.name)/\(arm.name) did not load")
                Thread.sleep(forTimeInterval: 0.8)
                let screenshot = app.screenshot()
                let path = URL(fileURLWithPath: output)
                    .appendingPathComponent("\(pose)-\(surface.name)-\(arm.name).png")
                try screenshot.pngRepresentation.write(to: path)
                app.terminate()
            }
        }
    }

    @MainActor
    private func waitFor(_ surface: Surface, in app: XCUIApplication) -> Bool {
        switch surface {
        case .songs:
            return app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH %@", "fst.songs.row."
            )).firstMatch.waitForExistence(timeout: FestivalApp.budget(20))
        case .profile:
            return app.buttons["fst.player.stat.overview.songs-played"]
                .waitForExistence(timeout: FestivalApp.budget(30))
        case .instrumentRankings:
            return app.buttons["fst.rankings.row.fixture-player-1"]
                .waitForExistence(timeout: FestivalApp.budget(20))
        case .songDetail:
            return app.descendants(matching: .any)["fst.song-detail.hero-title"]
                .waitForExistence(timeout: FestivalApp.budget(20))
        case .compete:
            return app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier BEGINSWITH %@", "fst.compete."
            )).firstMatch.waitForExistence(timeout: FestivalApp.budget(20))
        case .search:
            let field = app.descendants(matching: .any)["fst.global-search.field"]
            guard field.waitForExistence(timeout: FestivalApp.budget(10)) else { return false }
            field.typeText("Fixture")
            return app.buttons.matching(identifier: "fst.global-search.result.song").firstMatch
                .waitForExistence(timeout: FestivalApp.budget(10))
        case .settings:
            return app.navigationBars["Settings"].waitForExistence(timeout: FestivalApp.budget(10))
        }
    }
}
#endif
