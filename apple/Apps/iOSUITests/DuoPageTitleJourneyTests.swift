import UIKit
import XCTest

/// Every root page shows its complete system navigation title (pattern
/// page-tools-and-nav-chrome R14, issue #341), in whichever iPhone Duo pose the
/// simulator is in: run it once folded (the vertical bar, title at the top of the
/// page) and once unfolded (inner portrait, horizontal bar):
///
/// ```
/// python3 tools/mock_service.py --port 18341 &
/// python3 tools/ios_sim.py uitest --device duo --pose folded --set-pose --only DuoPageTitleJourneyTests
/// python3 tools/ios_sim.py uitest --device duo --pose unfolded --set-pose --rotate right --only DuoPageTitleJourneyTests
/// ```
///
/// On an ordinary iPhone it checks the same rule under the horizontal bar.
/// Item Shop, which phones push from Songs and the iPad sidebar shows as a root, keeps
/// the same system large title as the roots in every pose (#375): its title is exactly
/// as tall as Songs' and Settings', in the real pose and, on a Duo, in the simulated
/// unfolded windows (`FST_DEBUG_DUO_WINDOW`) for hosts that cannot script Device Hub.
/// Statistics, which phones push from the Profile button and drawer rather than show as a
/// tab (pattern R12, #337), opens through the same launch route the drawer uses. Its
/// no-profile state (momentary after Deselect) is held open with the Debug
/// `FST_DEBUG_KEEP_PROFILE_ROUTES=1` launch flag.
final class DuoPageTitleJourneyTests: XCTestCase {
    /// Loopback fixture service; `FST_TITLE_FIXTURE_URL` overrides the default port.
    private static let fixtureURL =
        ProcessInfo.processInfo.environment["FST_TITLE_FIXTURE_URL"] ?? "http://127.0.0.1:18341"

    /// The fixture player the profile-only roots are opened for.
    private static let player = (accountId: "fixture-player-1", displayName: "Fixture Player 1")

    /// Anonymous roots (Songs · Leaderboards · Settings).
    @MainActor
    func testAnonymousRootsShowFullTitle() throws {
        for (tab, title) in [("songs", "Songs"), ("leaderboards", "Leaderboards"), ("settings", "Settings")] {
            try assertRoot(tab: tab, title: title, withPlayer: false)
        }
    }

    /// Profile-only pages: Suggestions, and Statistics titled with the player's name.
    @MainActor
    func testPlayerRootsShowFullTitle() throws {
        try assertRoot(tab: "suggestions", title: "Suggestions", withPlayer: true)
        try assertRoot(tab: "statistics", title: Self.player.displayName, tabLabel: "Statistics",
                       withPlayer: true)
    }

    /// Statistics without a player (its "No Profile Selected" state) is titled
    /// "Statistics": the title comes from `festivalNavigationTitle("Statistics")` on that
    /// state alone, so dropping it fails here in both poses.
    @MainActor
    func testNoProfileStatisticsShowsFullTitle() throws {
        try assertRoot(tab: "statistics", title: "Statistics", withPlayer: false,
                       extraEnvironment: ["FST_DEBUG_KEEP_PROFILE_ROUTES": "1"],
                       requiredElement: "fst.statistics.empty")
    }

    /// Compete (every phone shell, Duo included) or Leaderboards and Rivals (the iPad
    /// sidebar set), whichever the tab policy shows for a selected player.
    @MainActor
    func testPlayerCompeteRootsShowFullTitle() throws {
        let app = launch(tab: "compete", withPlayer: true)
        if titleElement("Compete", in: app).waitForExistence(timeout: 15) {
            try assertFullTitle("Compete", in: app, tab: "compete")
            return
        }
        app.terminate()
        try assertRoot(tab: "leaderboards", title: "Leaderboards", withPlayer: true)
        try assertRoot(tab: "rivals", title: "Rivals", withPlayer: true)
    }

    /// The horizontal iPhone header draws Compete at the shared inline title size.
    @MainActor
    func testCompeteInlineTitleMatchesSharedTypography() throws {
        let app = launch(tab: "compete", withPlayer: true)
        defer { app.terminate() }
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        try XCTSkipIf(Self.isDuoWindow(window.frame.size) || UIDevice.current.userInterfaceIdiom != .phone)

        let title = titleElement("Compete", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        try assertFullTitle("Compete", in: app, tab: "compete")
        XCTAssertEqual(app.navigationBars.staticTexts.matching(identifier: "Compete").count, 1)
        let font = UIFont.systemFont(ofSize: 20, weight: .semibold)
        XCTAssertEqual(title.frame.height, font.lineHeight, accuracy: 1)
        let width = ("Compete" as NSString).size(withAttributes: [.font: font]).width
        XCTAssertEqual(title.frame.width, width, accuracy: 2)
    }

    /// Item Shop's title is the same size as the roots' in the simulator's real pose
    /// (#375): the system large title, never a larger or smaller custom one.
    @MainActor
    func testItemShopTitleMatchesRootTitleSize() throws {
        try assertItemShopMatchesRoots(environment: [:])
    }

    /// The same comparison in the unfolded inner landscape (vertical bar) and inner
    /// portrait (horizontal bar) layouts, simulated in the real window (`DebugDuoWindow`).
    /// Inner portrait floats page tools and so takes the iPhone header (pattern
    /// page-tools-and-nav-chrome R28, agent decision #633): every title, Item Shop's too,
    /// is the same leading inline title instead of a large one. Skips on a device that is
    /// not an iPhone Duo.
    @MainActor
    func testItemShopTitleMatchesRootTitleSizeUnfolded() throws {
        for window in ["unfolded-landscape", "unfolded-portrait"] {
            try assertItemShopMatchesRoots(environment: [
                "FST_DEBUG_DUO_WINDOW_REMOTE": "1",
                "FST_DEBUG_DUO_WINDOW": window,
            ])
        }
    }

    #if FST_UIKIT_PORT && compiler(>=6.4.4) && targetEnvironment(simulator)
    /// The shared vertical-bar rule keeps ordinary root titles painted on the cover.
    @MainActor
    func testSongsAndCompeteTitlesStayPaintedAfterScroll() throws {
        try assertPhysicalCoverTitles(opaqueAX5: false)
    }

    /// The same compact titles remain readable with the opaque scroll-edge fallback.
    @MainActor
    func testSongsAndCompeteTitlesStayPaintedAtOpaqueAX5() throws {
        try assertPhysicalCoverTitles(opaqueAX5: true)
    }

    /// PLAN S3: root destinations use Songs' leading title metrics on the unfolded Duo.
    @MainActor
    func testPhysicalUnfoldedRootsKeepLeadingRootSize() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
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
        hinge.angle = .pi
        let roots: [(tab: String, title: String, route: String?, player: Bool)] = [
            ("songs", "Songs", nil, false),
            ("suggestions", "Suggestions", nil, true),
            ("songs", "Item Shop", "shop", false),
            ("compete", "Compete", nil, true),
            ("compete", "Rivals", "rivals", true),
            ("compete", "Leaderboards", "leaderboards", true),
            ("settings", "Settings", nil, false),
            ("songs", Self.player.displayName, "statistics", true),
            ("compete", "Band 1 Member A + Band 1 Member B", "bandRankings:Band_Duets", false),
        ]
        var rootHeight: CGFloat?
        for root in roots {
            var extra: [String: String] = [:]
            if let route = root.route { extra["FST_DEBUG_ROUTE"] = route }
            let app = launch(tab: root.tab, withPlayer: root.player, extraEnvironment: extra)
            defer { app.terminate() }
            let window = app.windows.firstMatch
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                window.frame.width > window.frame.height
            }, "Expected the physical unfolded Duo window")
            if root.route == "bandRankings:Band_Duets" {
                let band = app.collectionViews["fst.band-rankings.rows"]
                    .buttons["fst.band-rankings.row.fixture-team-1"]
                XCTAssertTrue(band.waitForExistence(timeout: 20), "Band Rankings row is missing")
                band.tap()
            }
            let title = titleElement(root.title, in: app)
            XCTAssertTrue(title.waitForExistence(timeout: 20), "\(root.title) is missing")
            let bar = app.navigationBars[root.title]
            XCTAssertTrue(bar.waitForExistence(timeout: 5), "\(root.title) navigation bar is missing")
            if let rootHeight {
                XCTAssertEqual(title.frame.height, rootHeight, accuracy: 1, "\(root.title) title size")
            } else {
                rootHeight = title.frame.height
            }
            let leadingDistance = abs(title.frame.minX - bar.frame.minX)
            let centerDistance = abs(title.frame.midX - bar.frame.midX)
            XCTAssertLessThan(leadingDistance, centerDistance, "\(root.title) is not leading in \(bar.frame)")
            SongsUITestSupport.record(app, name: "duo-unfolded-root-\(root.tab)-\(root.route ?? "root")")
        }
    }

    @MainActor
    private func assertPhysicalCoverTitles(opaqueAX5: Bool) throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        device.orientation = .portrait
        hinge.angle = 0
        for (tab, label) in [("songs", "Songs"), ("compete", "Compete")] {
            let songs = tab == "songs"
            var environment = [
                "FST_API_BASE_URL": Self.fixtureURL,
                "FST_DEBUG_TAB": tab,
                "FST_UI_TEST_RESET_SONG_CARDS": "1",
            ]
            if songs {
                environment["FST_DEBUG_ANONYMOUS"] = "1"
            } else {
                environment["FST_DEBUG_PROFILE"] = "\(Self.player.accountId):\(Self.player.displayName)"
            }
            let app = FestivalApp.makeApp(environment)
            let size = opaqueAX5 ? UIContentSizeCategory.accessibilityExtraExtraExtraLarge : .large
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", size.rawValue,
                                    "-fst.accessibility.lessTransparency", opaqueAX5 ? "YES" : "NO"]
            app.launch()
            defer { app.terminate() }
            let title = titleElement(label, in: app)
            let window = app.windows.firstMatch
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                window.frame.size == CGSize(width: 466, height: 678) && title.isHittable
            }, "\(tab): expected the upright cover and a visible title")
            let scroller = songs ? app.collectionViews["fst.songs.list"] : app.scrollViews.firstMatch
            let firstSong = scroller.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.songs.row."))
            let firstHeading = scroller.staticTexts.matching(NSPredicate(format: "label == %@", "Leaderboards"))
            let firstContent = (songs ? firstSong : firstHeading).firstMatch
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) { firstContent.isHittable },
                          "\(tab): no painted content at the top")
            let top = songs ? scroller.buttons[firstContent.identifier] : firstContent
            let topY = top.frame.minY
            try assertPaintedTitle(title, label: label, state: "\(tab)-top", in: app)
            scroller.swipeUp()
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 8) {
                !top.exists || topY - top.frame.minY > 44
            }, "\(tab): content did not scroll")
            try assertPaintedTitle(title, label: label, state: "\(tab)-scrolled", in: app)
            for _ in 0..<3 where !top.isHittable || abs(top.frame.minY - topY) > 2 {
                scroller.swipeDown()
            }
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 8) {
                top.isHittable && abs(top.frame.minY - topY) <= 2
            }, "\(tab): content did not return to the top")
            try assertPaintedTitle(title, label: label, state: "\(tab)-returned", in: app)
        }
    }

    /// The same monogram identifies the selected player across the cover and both inner orientations.
    /// The native Profile title keeps the compact vertical-bar presentation on scroll;
    /// horizontal chrome retains its native large-title collapse.
    @MainActor
    func testPhysicalDuoProfileChromeKeepsTheAccountAndTitle() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        device.orientation = .portrait
        hinge.angle = 0

        let band = "Band_Duets/fixture-player-1:fixture-player-2/Fixture Band"
        let identities: [(name: String, launch: [String: String], label: String)] = [
            ("anonymous", [:], "Choose Profile"),
            ("band", ["FST_DEBUG_BAND": band], "Choose Profile"),
            ("player", ["FST_DEBUG_PROFILE": "\(Self.player.accountId):\(Self.player.displayName)"],
             "Profile: \(Self.player.displayName)"),
        ]
        for identity in identities {
            let app = FestivalApp.makeApp([
                "FST_API_BASE_URL": Self.fixtureURL, "FST_DEBUG_TAB": "songs",
                "FST_UI_TEST_CLEAR_PROFILE": "1", "FST_DEBUG_FLAT_BACKDROP": "1",
                "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off",
            ].merging(identity.launch) { _, value in value })
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
                "-fst.settings.metadataScore", "YES",
            ]
            app.launch()
            defer { app.terminate() }
            let window = app.windows.firstMatch
            let profile = app.buttons["fst.shell.profile"]
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                window.frame.size == CGSize(width: 466, height: 678)
                    && profile.exists && profile.isHittable && profile.label == identity.label
            }, "The \(identity.name) Profile action must be reachable on the cover")
            if identity.name == "band" {
                let song = app.buttons["fst.songs.row.fixture-pulse"]
                XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                    song.exists && song.label.contains("1,234,567")
                }, "The band fixture must apply its score without selecting a player")
            }
            SongsUITestSupport.record(app, name: "duo-cover-profile-\(identity.name)")
            guard identity.name == "player" else { continue }

            let name = Self.player.displayName
            let poses: [(String, UIDeviceOrientation, CGFloat, CGSize)] = [
                ("cover", .portrait, 0, CGSize(width: 466, height: 678)),
                ("inner-landscape", .portrait, .pi, CGSize(width: 951, height: 669)),
                ("inner-portrait", .landscapeLeft, .pi, CGSize(width: 669, height: 951)),
            ]
            for (pose, orientation, angle, size) in poses {
                device.orientation = orientation
                hinge.angle = angle
                XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                    window.frame.size == size && abs(hinge.angle - angle) < 0.05
                        && profile.isHittable && profile.label == identity.label
                }, "\(pose): selected Profile is reachable")
                SongsUITestSupport.waitUntilFrameSettles(profile)
                let image = try SongsUITestSupport.uprightDuoBitmap(app.screenshot(), window: window.frame)
                let pixels = try XCTUnwrap(ProfileAvatarPixels(image: image, pointWidth: size.width))
                let avatar = try XCTUnwrap(pixels.measure(
                    around: profile.frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
                ), "\(pose): the selected Profile button must paint its monogram")
                XCTAssertGreaterThanOrEqual(avatar.width, 20)
                XCTAssertEqual(avatar.width, avatar.height, accuracy: 2)
                SongsUITestSupport.record(app, name: "duo-profile-monogram-\(pose)")

                profile.tap()
                let scroller = app.scrollViews["fst.player.available"]
                XCTAssertTrue(scroller.waitForExistence(timeout: 20))
                let title = titleElement(name, in: app)
                let verticalBar = pose != "inner-portrait"
                XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) {
                    title.exists && title.frame.height > 0
                }, "\(pose): the native page title is not visible")
                let restingFrame = title.frame
                try assertFullTitle(name, in: app, tab: "profile-resting-\(pose)")
                scroller.swipeUp()
                if !verticalBar {
                    XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 8) {
                        title.exists && title.frame.height > 0 && title.frame.height < restingFrame.height - 1
                    }, "\(pose): the native Profile title must minimize to its inline line")
                    try assertFullTitle(name, in: app, tab: "profile-minimized-\(pose)")
                } else {
                    XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 8) {
                        title.exists && abs(title.frame.height - restingFrame.height) < 1
                    }, "\(pose): the vertical bar lost its compact page title")
                    SongsUITestSupport.record(app, name: "duo-profile-minimized-\(pose)")
                }
                for _ in 0..<4 where !title.exists || title.frame.height < restingFrame.height - 1 {
                    scroller.swipeDown()
                }
                XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 8) {
                    title.exists && abs(title.frame.height - restingFrame.height) < 1
                }, "\(pose): the native title did not return to its resting presentation")
                try assertFullTitle(name, in: app, tab: "profile-restored-\(pose)")
                XCTAssertTrue(ShellUITestSupport.backButton(in: app).isHittable)
                ShellUITestSupport.backButton(in: app).tap()
            }
        }
    }
    #endif

    // MARK: - Helpers

    /// Measure Songs, Settings and Item Shop (pushed on Songs through its launch route)
    /// in one layout and require Item Shop's title to be exactly as tall as the roots'
    /// (within half a point) and at least the system large title's height, or, in the
    /// simulated inner portrait window that floats page tools (#633), one inline line.
    ///
    /// - Parameter environment: Extra launch environment (a simulated Duo window).
    @MainActor
    private func assertItemShopMatchesRoots(environment: [String: String],
                                            file: StaticString = #filePath, line: UInt = #line) throws {
        let songs = try assertRoot(tab: "songs", title: "Songs", withPlayer: false,
                                   extraEnvironment: environment, file: file, line: line)
        let settings = try assertRoot(tab: "settings", title: "Settings", withPlayer: false,
                                      extraEnvironment: environment, file: file, line: line)
        let shop = try assertRoot(tab: "songs", title: "Item Shop", withPlayer: false,
                                  extraEnvironment: environment.merging(["FST_DEBUG_ROUTE": "shop"]) { _, new in new },
                                  file: file, line: line)
        let layout = environment["FST_DEBUG_DUO_WINDOW"] ?? "real pose"
        XCTAssertEqual(shop, songs, accuracy: 0.5,
                       "\(layout): Item Shop title \(shop) pt tall, Songs \(songs) pt", file: file, line: line)
        XCTAssertEqual(shop, settings, accuracy: 0.5,
                       "\(layout): Item Shop title \(shop) pt tall, Settings \(settings) pt", file: file, line: line)
        // A collapsed or inline title is one 17 pt line; the large title's line is ~41 pt.
        let inline = UIFont.systemFont(ofSize: 17, weight: .semibold).lineHeight
        if UIDevice.current.userInterfaceIdiom == .phone
            || environment["FST_DEBUG_DUO_WINDOW"] != nil {
            XCTAssertLessThan(shop, inline * 1.5,
                              "\(layout): Item Shop title \(shop) pt tall is not the native compact title",
                              file: file, line: line)
        } else {
            XCTAssertGreaterThan(shop, inline * 1.5,
                                 "\(layout): Item Shop title \(shop) pt tall is not the large title",
                                 file: file, line: line)
        }
    }

    /// Launch on `tab` and require its complete title at the top of the page.
    ///
    /// The launch tab is resolved against the first (standard phone) layout before the
    /// Duo's own one is published, so an unfolded launch can land on another root; the
    /// root is then selected from its visible tab, as a person would. With a simulated
    /// `FST_DEBUG_DUO_WINDOW` it first waits for the app to apply it, and skips when the
    /// device is not an iPhone Duo (no readout).
    ///
    /// - Returns: The title's height in points.
    @discardableResult
    @MainActor
    private func assertRoot(tab: String, title: String, tabLabel: String? = nil, withPlayer: Bool,
                            extraEnvironment: [String: String] = [:], requiredElement: String? = nil,
                            file: StaticString = #filePath, line: UInt = #line) throws -> CGFloat {
        let app = launch(tab: tab, withPlayer: withPlayer, extraEnvironment: extraEnvironment)
        defer { app.terminate() }
        if let window = extraEnvironment["FST_DEBUG_DUO_WINDOW"] {
            let real = app.windows.firstMatch
            XCTAssertTrue(real.waitForExistence(timeout: 15), file: file, line: line)
            guard Self.isDuoWindow(real.frame.size) else {
                throw XCTSkip("Not an iPhone Duo window (\(real.frame.size)): \(window) is not simulated")
            }
            let readout = app.staticTexts["fst.shell.debug.duo-window"]
            let reached = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label BEGINSWITH %@", "\(window) "), object: readout
            )
            XCTAssertEqual(XCTWaiter().wait(for: [reached], timeout: 15), .completed,
                           "The app never simulated \(window)", file: file, line: line)
        }
        if let requiredElement {
            XCTAssertTrue(
                app.descendants(matching: .any)[requiredElement].waitForExistence(timeout: 15),
                "\(tab): the \(requiredElement) state never appeared", file: file, line: line
            )
        }
        if !titleElement(title, in: app).waitForExistence(timeout: 15) {
            let control = SongsUITestSupport.rootControl(tabLabel ?? title, app: app)
            if control.waitForExistence(timeout: 3), control.isHittable { control.tap() }
        }
        XCTAssertTrue(
            titleElement(title, in: app).waitForExistence(timeout: 10),
            "\(tab): no \"\(title)\" title; navigation bars \(app.navigationBars.allElementsBoundByIndex.map(\.identifier))",
            file: file, line: line
        )
        try assertFullTitle(title, in: app, tab: tab, file: file, line: line)
        return titleElement(title, in: app).frame.height
    }

    /// Whether a real window is one of the iPhone Duo's (outer 466 × 678 or inner
    /// 951 × 669 pt, either orientation; `DebugDuoWindow.size`).
    private static func isDuoWindow(_ size: CGSize) -> Bool {
        let sides = [min(size.width, size.height).rounded(), max(size.width, size.height).rounded()]
        return sides == [466, 678] || sides == [669, 951]
    }

    /// Launch the fixture app on a root tab, anonymous or with the fixture player.
    @MainActor
    private func launch(tab: String, withPlayer: Bool,
                        extraEnvironment: [String: String] = [:]) -> XCUIApplication {
        var env = ["FST_API_BASE_URL": Self.fixtureURL, "FST_DEBUG_TAB": tab]
        env.merge(extraEnvironment) { _, extra in extra }
        if withPlayer {
            env["FST_DEBUG_PROFILE"] = "\(Self.player.accountId):\(Self.player.displayName)"
        } else {
            env["FST_DEBUG_ANONYMOUS"] = "1"
        }
        return FestivalApp.launch(env)
    }

    /// The page title text: a static text labelled `title` inside a navigation bar
    /// (the system keeps one for the title even beside the Duo vertical bar).
    @MainActor
    private func titleElement(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.navigationBars.staticTexts.matching(NSPredicate(format: "label == %@", title)).firstMatch
    }

    /// Require the title to sit fully on screen near the top and to be at least as wide
    /// as the whole string set in the smallest system title font (17 pt semibold; the app
    /// uses 20 pt inline and the system 34 pt large), so a truncated "S…" fails.
    @MainActor
    private func assertFullTitle(_ title: String, in app: XCUIApplication, tab: String,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let element = titleElement(title, in: app)
        let window = app.windows.firstMatch.frame
        let frame = element.frame
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "duo-title-\(tab)"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(element.isHittable || !frame.isEmpty, "\(tab): title not visible", file: file, line: line)
        XCTAssertTrue(window.contains(frame), "\(tab): title \(frame) leaves the window \(window)",
                      file: file, line: line)
        XCTAssertLessThan(frame.minY, window.minY + window.height / 3,
                          "\(tab): title \(frame) is not at the top of the page", file: file, line: line)
        let font = UIFont.systemFont(ofSize: 17, weight: .semibold)
        let minimum = (title as NSString).size(withAttributes: [.font: font]).width * 0.95
        XCTAssertGreaterThanOrEqual(
            frame.width, minimum,
            "\(tab): title \"\(title)\" is \(frame.width) pt wide, under the \(minimum) pt the whole string needs (truncated?)",
            file: file, line: line
        )
    }

    /// Require the live static-text title, not only the navigation bar's accessible name, to paint.
    @MainActor
    private func assertPaintedTitle(
        _ element: XCUIElement, label: String, state: String, in app: XCUIApplication
    ) throws {
        XCTAssertTrue(element.waitForExistence(timeout: 8), "\(state): the title left the tree")
        XCTAssertTrue(element.isHittable, "\(state): the title is not visible")
        XCTAssertEqual(app.navigationBars.staticTexts.matching(NSPredicate(format: "label == %@", label)).count,
                       1, "\(state): expected one native title")
        let reading = RecognizedText.recognize(element, label: label, frame: element.frame)
        XCTAssertTrue(RecognizedText.showsWhole(label, in: reading.text),
                      "\(state): the title did not paint: \(reading.text ?? "nothing")")
        try assertFullTitle(label, in: app, tab: state)
    }
}
