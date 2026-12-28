#if FST_UIKIT_PORT && targetEnvironment(simulator)
import XCTest

/// Opening a song from its Songs row centres the first-load spinner in the pushed page
/// (load-transition R13), on every form factor and supported orientation.
///
/// `UKSongDetailJourneyTests`' held-load tests open the page through a Debug hook, on the
/// Duo only. This follows the reader's path instead: a tap on the row and a real push,
/// which left the arc in the page's top-left corner.
///
/// Needs the loopback fixture (`tools/mock_service.py`). Run with
/// `python3 tools/ios_sim.py uitest --device iphone|ipad|duo --only SongDetailSpinnerJourneyTests`.
final class SongDetailSpinnerJourneyTests: XCTestCase {
    /// One physical state to open the song in.
    private struct Pose {
        let name: String
        var orientation = UIDeviceOrientation.portrait
        /// Duo hinge angle in radians; nil on a device without a hinge.
        var angle: CGFloat?
        /// The Duo window the pose must reach.
        var window: CGSize?
    }

    private static var isDuo: Bool {
        (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo")
    }

    override func setUp() {
        continueAfterFailure = false
    }

    private static func setShopHold(_ phase: String) async throws {
        var url = try XCTUnwrap(URLComponents(string: SongsUITestSupport.fixtureURL))
        guard url.scheme == "http", url.host == "127.0.0.1" || url.host == "localhost" else {
            throw XCTSkip("The Shop hold requires a loopback fixture")
        }
        url.path = "/__fixture__/hold-shop"
        url.queryItems = [URLQueryItem(name: "phase", value: phase)]
        let (_, response) = try await URLSession.shared.data(
            for: URLRequest(url: try XCTUnwrap(url.url), timeoutInterval: 5)
        )
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    /// iPhone: portrait, its only orientation. iPad: portrait and landscape.
    @MainActor
    func testSpinnerIsCentredWhenASongOpensFromSongs() async throws {
        try XCTSkipIf(Self.isDuo, "The Duo has its own pose test")
        let poses = UIDevice.current.userInterfaceIdiom == .pad
            ? [Pose(name: "ipad-portrait"), Pose(name: "ipad-landscape", orientation: .landscapeLeft)]
            : [Pose(name: "iphone-portrait")]
        for pose in poses { try await assertSpinnerIsCentred(in: pose) }
    }

    #if compiler(>=6.4.4)
    /// Duo: cover, unfolded landscape and portrait, and half open.
    @MainActor
    func testSpinnerIsCentredInEveryDuoPose() async throws {
        try XCTSkipUnless(Self.isDuo, "iPhone Duo only")
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let hinge = try XCTUnwrap(XCUIDevice.shared.hinge, "The Duo simulator has no XCUIHinge")
        let original = hinge.angle
        defer { hinge.angle = original }
        for pose in [
            Pose(name: "duo-unfolded-landscape", angle: .pi, window: CGSize(width: 951, height: 669)),
            Pose(name: "duo-unfolded-portrait", orientation: .landscapeLeft, angle: .pi,
                 window: CGSize(width: 669, height: 951)),
            Pose(name: "duo-half-open", angle: .pi / 2, window: CGSize(width: 951, height: 669)),
            Pose(name: "duo-cover", angle: 0, window: CGSize(width: 466, height: 678)),
        ] {
            hinge.angle = try XCTUnwrap(pose.angle)
            try await assertSpinnerIsCentred(in: pose)
        }
    }
    #endif

    /// Opens a song with its first load held and measures the spinner in the pushed page.
    @MainActor
    private func assertSpinnerIsCentred(in pose: Pose) async throws {
        let device = XCUIDevice.shared
        let originalOrientation = device.orientation
        device.orientation = pose.orientation
        try await Self.setShopHold("hold")
        addTeardownBlock { try await Self.setShopHold("release") }
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_STILL_BACKGROUND": "1",
            "FST_DEBUG_SONG_DETAIL_SAFE_AREA": "1",
        ])
        app.launch()
        defer {
            app.terminate()
            device.orientation = originalOrientation
        }
        let window = app.windows.firstMatch
        if let size = pose.window {
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                abs(window.frame.width - size.width) < 1 && abs(window.frame.height - size.height) < 1
            }, "\(pose.name): expected \(size), got \(window.frame)")
        } else if UIDevice.current.userInterfaceIdiom == .pad {
            let landscape = pose.orientation.isLandscape
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                (window.frame.width > window.frame.height) == landscape
            }, "\(pose.name): got \(window.frame)")
        }

        let row = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(25)), "\(pose.name): no Songs row")
        SongsUITestSupport.waitUntilFrameSettles(row)
        row.tap()

        let loading = app.activityIndicators.matching(identifier: "fst.song-detail.loading")
        let spinner = loading.firstMatch
        XCTAssertTrue(spinner.waitForExistence(timeout: FestivalApp.budget(10)), "\(pose.name): no spinner")
        SongsUITestSupport.waitUntilFrameSettles(spinner)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "song-detail-spinner-\(pose.name)"
        shot.lifetime = .keepAlways
        add(shot)

        // Role, name and count: one busy stop, on the visible arc.
        XCTAssertEqual(loading.count, 1)
        XCTAssertEqual(spinner.label, "Loading Fixture Pulse")
        let frame = spinner.frame
        XCTAssertEqual(frame.width, 48, accuracy: 1)
        XCTAssertEqual(frame.height, 48, accuracy: 1)

        let probe = app.descendants(matching: .any)["fst.song-detail.debug.safe-area"]
        XCTAssertTrue(probe.waitForExistence(timeout: 5), "\(pose.name): no safe-area probe")
        let region = probe.frame
        let evidence = XCTAttachment(string: "window \(window.frame); page \(region); spinner \(frame)")
        evidence.name = "song-detail-spinner-\(pose.name)-geometry"
        evidence.lifetime = .keepAlways
        add(evidence)
        XCTAssertTrue(region.contains(frame), "\(pose.name): \(frame) is outside \(region)")
        if let angle = pose.angle, angle > 0.1, angle < .pi - 0.1 {
            // Half open: centred on one side of the hinge, never on it.
            let hinge = window.frame.midX
            XCTAssertTrue(frame.maxX < hinge || frame.minX > hinge, "\(pose.name): \(frame) sits on the hinge")
        } else {
            XCTAssertEqual(frame.midX, region.midX, accuracy: 1, "\(pose.name): \(frame) in \(region)")
        }
        XCTAssertEqual(frame.midY, region.midY, accuracy: 1, "\(pose.name): \(frame) in \(region)")
        try await Self.setShopHold("release")
        XCTAssertTrue(
            app.descendants(matching: .any)["fst.song-detail.hero-title"].waitForExistence(timeout: FestivalApp.budget(20)),
            "\(pose.name): the song did not load after release"
        )
    }
}
#endif
