import UIKit
import XCTest

/// Fixture-backed native journeys for the Item Shop: public offers, Song Detail hand-off, empty/error states and Settings hide/highlight propagation.
///
/// Migrated from the legacy `FestivalMobileUITests` monolith (Wave 3 UX-test triage). Shared
/// fixture-launch, Settings/Filter/Sort scrolling and pixel-accessibility helpers live in
/// ``SongsUITestSupport`` so this file, ``SongDetailJourneyTests`` and ``ShopJourneyTests`` can
/// each carry only their own journeys.
final class ShopJourneyTests: XCTestCase {
    /// A cold Shop launch exposes a live unverified feed as offers plus a distinct notice.
    ///
    /// - Throws: A fixture setup error, a failed launch, or an inaccessible notice.
    @MainActor
    func testColdShopLaunchShowsUnverifiedOffers() throws {
        continueAfterFailure = false
        guard let fixture = ProcessInfo.processInfo.environment["FST_SHOP_UNPINNED_FIXTURE_URL"] else {
            throw XCTSkip("Run mock_service.py with --unpinned and set TEST_RUNNER_FST_SHOP_UNPINNED_FIXTURE_URL.")
        }
        let origin = try XCTUnwrap(
            URLComponents(string: fixture)
                .flatMap { $0.scheme == "http" && $0.host == "127.0.0.1" ? $0.url : nil },
            "The Shop parity fixture must use a loopback HTTP origin."
        )
        XCUIDevice.shared.orientation = .portrait
        let app = FestivalApp.launch([
            "FST_API_BASE_URL": origin.absoluteString,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_WHATS_NEW": "off",
            "FST_DEBUG_ROUTE": "shop",
        ])
        let notice = app.staticTexts["Showing live shop without publication verification"]
        XCTAssertTrue(notice.waitForExistence(timeout: FestivalApp.budget(15)))
        let orbit = app.buttons["fst.shop.song.fixture-orbit"]
        let pulse = app.buttons["fst.shop.song.fixture-pulse"]
        XCTAssertTrue(orbit.exists)
        XCTAssertTrue(pulse.exists)
        XCTAssertLessThan(notice.frame.midY, min(orbit.frame.midY, pulse.frame.midY))
        XCTAssertFalse(app.buttons["fst.service-status.retry"].exists)
        SongsUITestSupport.record(app, name: "shop-cold-unverified-offers")
    }

    /// Hiding an open Shop returns its Songs stack to the catalogue with a dismissible reason.
    ///
    /// - Throws: Unavailable Settings navigation, a missing route or inaccessible feedback.
    @MainActor
    func testHidingOpenShopShowsSongsNotice() throws {
        try checkHidingOpenShopNotice(textSize: .large)
    }

    #if FST_UIKIT_PORT
    /// The Shop drawer entry owns one route on Songs when invoked from another tab,
    /// and the debug Shop tab uses the same one-step Back path.
    @MainActor
    func testShopFromAnotherTabHasOneSongsBackStep() throws {
        continueAfterFailure = false
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let originalOrientation = XCUIDevice.shared.orientation
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
        app.launchEnvironment["FST_DEBUG_TAB"] = "settings"
        app.launchArguments += ["-fst.settings.hideShop", "NO", "-fst.shop.viewMode", "list"]
        func launch() {
            app.launch()
            if isPad {
                XCTAssertTrue(WindowResize.fill(app), "Shop navigation needs a filled iPad window: \(app.windows.firstMatch.frame)")
            }
        }
        launch()
        defer {
            app.terminate()
            if isPad { XCUIDevice.shared.orientation = originalOrientation }
        }

        SongsUITestSupport.openItemShop(in: app)
        XCTAssertTrue(app.buttons["fst.shop.song.fixture-pulse"].waitForExistence(timeout: FestivalApp.budget(15)))

        let systemBack = app.buttons["BackButton"]
        XCTAssertTrue(systemBack.waitForExistence(timeout: FestivalApp.budget(10)),
                      "Pushed Shop exposes the native Back button")
        XCTAssertTrue(systemBack.isHittable, "Pushed Shop's native Back button is reachable")
        XCTAssertFalse(app.buttons["fst.shell.drawer.open"].exists,
                       "Pushed Shop does not expose a root drawer opener")
        systemBack.tap()
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: FestivalApp.budget(15)),
                      "One Back from Shop reaches the Songs root")
        XCTAssertFalse(app.buttons["fst.shop.song.fixture-pulse"].exists)
        let drawer = app.buttons["fst.shell.drawer.open"]
        XCTAssertTrue(drawer.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertTrue(drawer.isHittable)

        app.terminate()
        app.launchEnvironment["FST_DEBUG_TAB"] = "shop"
        launch()
        XCTAssertTrue(app.buttons["fst.shop.song.fixture-pulse"].waitForExistence(timeout: FestivalApp.budget(15)),
                      "the debug Shop tab resolves to Songs' Shop route")
        let debugBack = app.buttons["BackButton"]
        XCTAssertTrue(debugBack.waitForExistence(timeout: FestivalApp.budget(10)),
                      "The debug Shop route exposes the native Back button")
        XCTAssertTrue(debugBack.isHittable, "The debug Shop route's native Back button is reachable")
        debugBack.tap()
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: FestivalApp.budget(15)),
                      "the debug Shop tab also keeps one Back step to Songs")
    }

    /// The list link and Song Detail action each open a native browser and return in place.
    @MainActor
    func testOfficialShopLinksReturnFromInAppBrowser() throws {
        continueAfterFailure = false
        #if compiler(>=6.4.4) && targetEnvironment(simulator)
        let isDuo = (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo")
        let restorePose: (() -> Void)?
        if #available(iOS 27.3, *), isDuo {
            let device = XCUIDevice.shared
            let hinge = try XCTUnwrap(device.hinge)
            let orientation = device.orientation
            let angle = hinge.angle
            device.orientation = .portrait
            hinge.angle = 0
            restorePose = {
                device.orientation = orientation
                hinge.angle = angle
            }
        } else {
            restorePose = nil
        }
        defer { restorePose?() }
        #endif
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": ProcessInfo.processInfo.environment["FST_SHOP_DENSE_FIXTURE_URL"]
                ?? SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_SHOP_BROWSER": "1",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_TAB": "shop",
        ])
        app.launchArguments += ["-fst.settings.hideShop", "NO", "-fst.shop.viewMode", "list", "-fst.shop.offerFilter", ""]
        app.launch()
        defer { app.terminate() }
        #if compiler(>=6.4.4) && targetEnvironment(simulator)
        if isDuo {
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) {
                app.windows.firstMatch.frame.size == CGSize(width: 466, height: 678)
            }, "The system browser journey uses the physical Duo cover")
        }
        #endif
        let link = app.links["fst.shop.external.fixture-pulse"]
        XCTAssertTrue(link.waitForExistence(timeout: 15))
        XCTAssertTrue(link.label.contains("Open Official Item Shop"))
        let frame = link.frame
        link.tap()
        dismissFixtureShopBrowser(in: app)
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 8) { link.isHittable && link.frame == frame })

        app.buttons["fst.shop.song.fixture-pulse"].tap()
        let detailLink = app.descendants(matching: .any).matching(identifier: "fst.song-detail.shop").firstMatch
        XCTAssertTrue(detailLink.waitForExistence(timeout: 15) && detailLink.isHittable)
        XCTAssertTrue(detailLink.label.contains("Item Shop"))
        let detailFrame = detailLink.frame
        detailLink.tap()
        dismissFixtureShopBrowser(in: app)
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 8) {
            detailLink.isHittable && detailLink.frame == detailFrame
        })
    }

    @MainActor
    private func dismissFixtureShopBrowser(in app: XCUIApplication) {
        let page = app.webViews.staticTexts["Fixture Item Shop"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), "The system browser loads the fixture inside the app")
        let titles = ["Close", "Done", "Dismiss"]
        let dismissButtons = app.buttons.matching(NSPredicate(
            format: "label IN %@ OR identifier IN %@", titles, titles + ["CancelBarItemButton"]
        ))
        var visibleDismiss: XCUIElement?
        guard FeedbackJourney.waitUntil(timeout: 5, {
            visibleDismiss = dismissButtons.allElementsBoundByIndex.first(where: \.isHittable)
            return visibleDismiss != nil
        }), let dismiss = visibleDismiss else {
            XCTFail("The system browser needs a named, reachable dismissal action.\n\(app.debugDescription)")
            return
        }
        XCTAssertTrue((titles + ["Cancel"]).contains(dismiss.label))
        XCTAssertGreaterThanOrEqual(dismiss.frame.width, 44)
        XCTAssertGreaterThanOrEqual(dismiss.frame.height, 44)
        dismiss.tap()
        XCTAssertTrue(page.waitForNonExistence(timeout: 10))
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// Measure square, readable Shop cards on the same physical Duo through a hinge change and rotation.
    @MainActor
    func testPhysicalDuoShopGridKeepsReadableOffersAcrossPoses() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        let denseFixture = environment["FST_SHOP_DENSE_FIXTURE_URL"]
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": denseFixture ?? SongsUITestSupport.fixtureURL, "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_TAB": "shop", "FST_DEBUG_FLAT_BACKDROP": "1",
            "FST_UI_TEST_SHOP_BROWSER": denseFixture == nil ? "0" : "1",
        ])
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.settings.hideShop", "NO", "-fst.shop.viewMode", "grid", "-fst.shop.offerFilter", "",
        ]
        defer {
            app.terminate()
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        device.orientation = .portrait
        hinge.angle = .pi
        app.launch()
        let window = app.windows.firstMatch
        let pulse = app.links["fst.shop.external.fixture-pulse"]
        let orbit = app.links["fst.shop.external.fixture-orbit"]

        func check(_ pose: String, width: CGFloat, height: CGFloat, angle: CGFloat) {
            var tiles = [(pulse, "Fixture Pulse"), (orbit, "Fixture Orbit")]
            if denseFixture != nil, pose == "portrait" {
                tiles.append((app.links["fst.shop.external.fixture-cadence"], "Fixture Cadence"))
            }
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                window.frame.size == CGSize(width: width, height: height) && abs(hinge.angle - angle) < 0.05
                    && tiles.allSatisfy { $0.0.isHittable && abs($0.0.frame.minY - pulse.frame.minY) < 1 }
            }, "\(pose) did not present \(tiles.count) Shop cards in the first row")
            SongsUITestSupport.record(app, name: "physical-duo-shop-grid-\(pose)")
            let frames = tiles.map { "\($0.1): \($0.0.frame)" }.joined(separator: "; ")
            let geometry = XCTAttachment(string: "\(window.frame) \(frames)")
            geometry.name = "physical-duo-shop-grid-\(pose)-geometry"
            geometry.lifetime = .keepAlways
            add(geometry)
            for (tile, title) in tiles {
                XCTAssertTrue(tile.label.hasPrefix(title))
                XCTAssertTrue(tile.label.hasSuffix("Open Official Item Shop"))
                XCTAssertGreaterThanOrEqual(tile.frame.width, pose == "portrait" ? 190 : 160)
                XCTAssertEqual(tile.frame.width, tile.frame.height, accuracy: 1)
                let reading = RecognizedText.recognize(tile, label: title, frame: tile.frame)
                XCTAssertTrue(RecognizedText.showsWhole(title, in: reading.text), "\(pose): \(reading.text ?? "No paint")")
                if angle < .pi {
                    XCTAssertFalse((tile.frame.minX...tile.frame.maxX).contains(window.frame.midX))
                }
            }
            let sortedFrames = tiles.map { $0.0.frame }.sorted { $0.minX < $1.minX }
            for (left, right) in zip(sortedFrames, sortedFrames.dropFirst()) {
                XCTAssertGreaterThanOrEqual(right.minX - left.maxX, 11)
            }
        }

        check("flat", width: 951, height: 669, angle: .pi)
        hinge.angle = .pi / 2
        check("book", width: 951, height: 669, angle: .pi / 2)
        hinge.angle = .pi
        device.orientation = .landscapeLeft
        check("portrait", width: 669, height: 951, angle: .pi)
        if denseFixture != nil {
            let frame = pulse.frame
            pulse.tap()
            dismissFixtureShopBrowser(in: app)
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 8) { pulse.isHittable && pulse.frame == frame })
        }
    }
    #endif
    #endif

    /// The book Settings title toggles only the Shop drawer entry and preserves the highlight choice.
    @MainActor
    func testBookSettingsHideAndRestoreShopInDrawer() throws {
        continueAfterFailure = false
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_DEBUG_TAB"] = "settings"
        app.launchEnvironment["FST_DEBUG_FIRST_RUN"] = "off"
        app.launchEnvironment["FST_DEBUG_WHATS_NEW"] = "off"
        app.launchEnvironment["FST_DEBUG_FLAT_BACKDROP"] = "1"
        app.launchEnvironment["FST_DEBUG_DUO_WINDOW_REMOTE"] = "1"
        app.launchEnvironment["FST_DEBUG_DUO_WINDOW"] = "book"
        app.launchArguments += ["-fst.accessibility.reduceMotion", "YES"]
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch.frame
        try XCTSkipUnless(window.width > 850 && window.width > window.height, "Requires the Duo inner landscape display")
        let pose = app.staticTexts["fst.shell.debug.duo-window"]
        XCTAssertTrue(pose.label.hasPrefix("book "), "Expected the book layout, got \(pose.label)")

        let hide = app.switches["fst.settings.hide-shop"]
        let highlight = app.switches["fst.settings.shop-highlights"]
        func openShopSettings() {
            ShellUITestSupport.tapToolbarItem("fst.quick-links.open", overflowLabels: ["Quick Links"], in: app)
            FestivalApp.quickLinkRow("item-shop", label: "Item Shop", in: app).tap()
            app.buttons["fst.settings.topic.itemShop"].tap()
            XCTAssertTrue(hide.waitForExistence(timeout: FestivalApp.budget(5)))
        }
        openShopSettings()
        let original = try XCTUnwrap(hide.value as? String)
        let originalHighlight = try XCTUnwrap(highlight.value as? String)
        addTeardownBlock { @MainActor in
            app.launch()
            defer { app.terminate() }
            openShopSettings()
            SongsUITestSupport.setSwitch(hide, to: "0")
            SongsUITestSupport.setSwitch(highlight, to: originalHighlight)
            SongsUITestSupport.setSwitch(hide, to: original)
        }
        SongsUITestSupport.setSwitch(hide, to: "0")
        SongsUITestSupport.setSwitch(highlight, to: "1")

        func checkDrawer(shopVisible: Bool, phase: String) {
            ShellUITestSupport.tapToolbarItem(
                "fst.shell.drawer.open", overflowLabels: ["Menu", "Open Navigation"], in: app
            )
            let drawer = app.descendants(matching: .any)["fst.shell.drawer"]
            XCTAssertTrue(drawer.waitForExistence(timeout: FestivalApp.budget(5)))
            let expected = ["close", "songs", "leaderboards"] + (shopVisible ? ["shop"] : []) + ["select-profile", "settings"]
            let buttons = drawer.buttons.allElementsBoundByIndex.sorted { $0.frame.minY < $1.frame.minY }
            XCTAssertEqual(buttons.map(\.identifier), expected.map { "fst.shell.drawer.\($0)" })
            SongsUITestSupport.record(app, name: "book-shop-drawer-\(phase)")
            drawer.buttons["fst.shell.drawer.close"].tap()
            XCTAssertTrue(drawer.waitForNonExistence(timeout: FestivalApp.budget(5)))
        }

        func checkSetting(hidden: Bool, phase: String) {
            let value = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", hidden ? "1" : "0"), object: hide
            )
            XCTAssertEqual(XCTWaiter.wait(for: [value], timeout: FestivalApp.budget(5)), .completed)
            XCTAssertTrue(hide.label.hasPrefix("Hide Item Shop"))
            XCTAssertGreaterThanOrEqual(hide.frame.height, 44)
            XCTAssertEqual(highlight.isEnabled, !hidden)
            XCTAssertEqual(highlight.value as? String, "1")
            SongsUITestSupport.record(app, name: "book-shop-setting-\(phase)")
        }

        for (phase, hidden) in [("shown", false), ("hidden", true), ("restored", false)] {
            if phase != "shown" {
                SongsUITestSupport.waitUntilFrameSettles(hide)
                XCTAssertTrue(hide.isHittable)
                hide.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.25)).tap()
            }
            checkSetting(hidden: hidden, phase: phase)
            checkDrawer(shopVisible: !hidden, phase: phase)
        }
    }

    #if FST_UIKIT_PORT
    /// The route change remains explicit and dismissible at the largest Dynamic Type size.
    @MainActor
    func testHidingOpenShopShowsReadableNoticeAtAX5() throws {
        try checkHidingOpenShopNotice(textSize: .accessibilityExtraExtraExtraLarge)
    }

    /// The notice and its action stay on the same side of the active Duo fold.
    @MainActor
    func testHidingOpenShopKeepsAX5NoticeClearOfBookFold() throws {
        try checkHidingOpenShopNotice(textSize: .accessibilityExtraExtraExtraLarge, book: true)
    }
    #endif

    /// Drives the native setting and verifies the returned Songs notice.
    ///
    /// - Parameters:
    ///   - textSize: The preferred content size to use for the entire journey.
    ///   - book: Whether to verify the notice on the Duo inner display with an active fold.
    @MainActor
    private func checkHidingOpenShopNotice(textSize: UIContentSizeCategory, book: Bool = false) throws {
        continueAfterFailure = false
        if !book { XCUIDevice.shared.orientation = .portrait }
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
        app.launchEnvironment["FST_DEBUG_FIRST_RUN"] = "off"
        app.launchEnvironment["FST_DEBUG_WHATS_NEW"] = "off"
        app.launchEnvironment["FST_DEBUG_TAB"] = "settings"
        if book {
            app.launchEnvironment["FST_DEBUG_DUO_WINDOW_REMOTE"] = "1"
            app.launchEnvironment["FST_DEBUG_DUO_WINDOW"] = "book"
        }
        app.launchArguments += [
            "-fst.songs.sortMode", "title",
            "-fst.accessibility.reduceMotion", "YES",
            "-UIPreferredContentSizeCategoryName", textSize.rawValue,
        ]
        func selectFromDrawer(_ section: String) {
            ShellUITestSupport.tapToolbarItem(
                "fst.shell.drawer.open", overflowLabels: ["Menu", "Open Navigation"], in: app
            )
            app.buttons["fst.shell.drawer.\(section)"].tap()
        }
        func revealHideShop(_ hidden: XCUIElement) {
            #if FST_UIKIT_PORT
            ShellUITestSupport.openSettingsTopic("itemShop", showing: hidden, in: app)
            #else
            if textSize.isAccessibilityCategory {
                ShellUITestSupport.tapToolbarItem(
                    "fst.quick-links.open", overflowLabels: ["Quick Links"], in: app
                )
                FestivalApp.quickLinkRow("item-shop", label: "Item Shop", in: app).tap()
                if book {
                    app.buttons["fst.settings.topic.itemShop"].tap()
                    XCTAssertTrue(hidden.waitForExistence(timeout: FestivalApp.budget(5)))
                    XCTAssertTrue(hidden.isHittable)
                    return
                }
            }
            #endif
            SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        }

        app.launch()
        if book {
            let window = app.windows.firstMatch.frame
            try XCTSkipUnless(window.width > 850 && window.width > window.height, "Requires the Duo inner landscape display")
        }
        let hidden = app.switches["fst.settings.hide-shop"]
        defer { app.terminate() }
        revealHideShop(hidden)
        let original = try XCTUnwrap(hidden.value as? String)
        addTeardownBlock { @MainActor in
            app.terminate()
            app.launchEnvironment["FST_DEBUG_TAB"] = "settings"
            app.launchEnvironment["FST_DEBUG_ROUTE"] = nil
            app.launch()
            defer { app.terminate() }
            revealHideShop(hidden)
            SongsUITestSupport.setSwitch(hidden, to: original)
        }
        SongsUITestSupport.setSwitch(hidden, to: "0")

        app.terminate()
        app.launchEnvironment["FST_DEBUG_TAB"] = "settings"
        app.launchEnvironment["FST_DEBUG_ROUTE"] = nil
        app.launch()
        SongsUITestSupport.openItemShop(in: app)
        let offer = app.buttons["fst.shop.song.fixture-pulse"]
        XCTAssertTrue(offer.waitForExistence(timeout: FestivalApp.budget(15)))
        let settings = try XCTUnwrap(ShellUITestSupport.tabButtons("Settings", in: app).first(where: \.isHittable))
        settings.tap()
        revealHideShop(hidden)
        SongsUITestSupport.setSwitch(hidden, to: "1")
        if book {
            let songs = try XCTUnwrap(ShellUITestSupport.tabButtons("Songs", in: app).first(where: \.isHittable))
            songs.tap()
        } else {
            selectFromDrawer("songs")
        }

        let noticeText = "Item Shop was hidden. Returned to Songs."
        let songID = "fst.songs.row.fixture-pulse"
        let notice = app.staticTexts[noticeText]
        let song = app.buttons[songID]
        XCTAssertTrue(notice.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(song.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertLessThan(notice.frame.midY, song.frame.midY)
        XCTAssertFalse(offer.exists)
        #if FST_UIKIT_PORT
        let dismissID = "fst.songs.navigation-notice.dismiss"
        let dismiss = app.buttons[dismissID]
        XCTAssertEqual(dismiss.label, "Dismiss")
        XCTAssertTrue(dismiss.isHittable)
        XCTAssertGreaterThanOrEqual(dismiss.frame.width, 44)
        XCTAssertGreaterThanOrEqual(dismiss.frame.height, 44)
        if textSize.isAccessibilityCategory {
            XCTAssertLessThanOrEqual(notice.frame.maxY, dismiss.frame.minY)
        } else {
            XCTAssertLessThan(notice.frame.height, 20, "The default-size notice is a single footnote line")
            XCTAssertLessThan(notice.frame.maxX, dismiss.frame.minX)
        }
        let order = try FestivalApp.snapshotNodes(in: app) { node in
            (node.elementType == .staticText && node.label == noticeText)
                || (node.elementType == .button && [dismissID, songID].contains(node.identifier))
        }
        XCTAssertEqual(order.map { $0.elementType == .staticText ? $0.label : $0.identifier }, [noticeText, dismissID, songID])
        SongsUITestSupport.record(app, name: book ? "shop-hidden-notice-book-AX5" : "shop-hidden-notice-\(textSize.rawValue)")
        if book {
            let readout = app.staticTexts["fst.shell.debug.duo-window"]
            XCTAssertTrue(readout.label.hasPrefix("book width=regular"))
            let fold = try XCTUnwrap(readout.label.components(separatedBy: " fold=").last.flatMap(Double.init))
            let foldX = app.windows.firstMatch.frame.minX + CGFloat(fold)
            let bookMessage = notice.frame
            let bookAction = dismiss.frame
            XCTAssertLessThanOrEqual(
                max(bookMessage.maxX, bookAction.maxX), foldX - 12,
                "The message and its touch target must clear the full fold band"
            )

            DuoWindowSwitch.post("unfolded-landscape")
            waitForDuoPose("unfolded-landscape", readout: readout)
            XCTAssertGreaterThan(notice.frame.maxX, foldX + 12, "Without a fold the notice should use the free width")
            XCTAssertLessThan(notice.frame.height, bookMessage.height)
            XCTAssertTrue(dismiss.isHittable && song.exists)
            SongsUITestSupport.record(app, name: "shop-hidden-notice-unfolded-AX5")

            DuoWindowSwitch.post("book")
            waitForDuoPose("book", readout: readout)
            XCTAssertEqual(dismiss.frame.maxX, bookAction.maxX, accuracy: 1)
            XCTAssertEqual(notice.frame.height, bookMessage.height, accuracy: 1)
        }
        if textSize.isAccessibilityCategory {
            XCTAssertGreaterThan(notice.frame.height, 60, "The complete message should wrap in the enlarged font")
        }
        let empty = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "No Results for")).firstMatch
        if !textSize.isAccessibilityCategory {
            let search = SongsUITestSupport.songsSearchField(in: app)
            search.tap()
            search.typeText("zzzz\n")
            XCTAssertTrue(empty.waitForExistence(timeout: FestivalApp.budget(10)))
            XCTAssertTrue(notice.exists)
            XCTAssertTrue(dismiss.isHittable)
        }
        dismiss.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.08)).tap()
        if textSize.isAccessibilityCategory {
            XCTAssertTrue(song.exists)
        } else {
            XCTAssertTrue(empty.exists)
        }
        #else
        app.buttons["Dismiss"].tap()
        XCTAssertTrue(song.exists)
        #endif
        XCTAssertTrue(notice.waitForNonExistence(timeout: FestivalApp.budget(5)))
    }

    /// Waits for the shell to apply a simulated pose on the real inner display.
    ///
    /// - Parameters:
    ///   - pose: The simulated Duo window name.
    ///   - readout: The shell's resolved-layout label.
    @MainActor
    private func waitForDuoPose(_ pose: String, readout: XCUIElement) {
        let resolved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label BEGINSWITH %@", "\(pose) width=regular"), object: readout
        )
        XCTAssertEqual(XCTWaiter.wait(for: [resolved], timeout: FestivalApp.budget(5)), .completed)
    }

    /// A public Shop feed opens without adding a fourth compact tab.
    ///
    /// - Throws: Missing real fixture offers, unsafe outbound action or broken Song Detail.
    @MainActor
    func testPublicShopOffersAndSongDetailNavigation() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launch()
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: 15))
        SongsUITestSupport.openItemShop(in: app)
        let leaving = app.descendants(matching: .any).matching(
            identifier: "fst.shop.badge.leaving.fixture-orbit"
        ).firstMatch
        let fresh = app.descendants(matching: .any).matching(
            identifier: "fst.shop.badge.new.fixture-pulse"
        ).firstMatch
        XCTAssertTrue(leaving.waitForExistence(timeout: 15))
        XCTAssertTrue(fresh.exists)
        let official = app.descendants(matching: .any).matching(
            identifier: "fst.shop.external.fixture-pulse"
        ).firstMatch
        XCTAssertTrue(official.exists)
        XCTAssertTrue(official.label.contains("Official Item Shop"))
        if UIDevice.current.userInterfaceIdiom == .pad {
            let toggle = app.buttons["fst.shop.view-toggle"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 10))
            let current = toggle.label
            toggle.tap()
            XCTAssertNotEqual(toggle.label, current)
            toggle.tap()
            XCTAssertEqual(toggle.label, current)
        } else {
            // The Shop opens inside Songs navigation, never as its own compact tab.
            let shopTab = app.tabBars.buttons.matching(
                NSPredicate(format: "label CONTAINS[c] %@", "Shop")
            )
            XCTAssertEqual(shopTab.count, 0)
            XCTAssertTrue(app.tabBars.buttons["Songs"].exists)
        }
        SongsUITestSupport.record(app, name: "shop-populated-offers")
        try app.performAccessibilityAudit(for: .all)
        let detail = app.buttons["fst.shop.song.fixture-pulse"]
        XCTAssertTrue(detail.waitForExistence(timeout: 10))
        detail.tap()
        XCTAssertTrue(app.staticTexts["Intensity"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["fst.song-detail.paths"].exists)
    }

    /// Issues #19, #376: the Filter sheet starts with every switch on, turning one off hides
    /// that group live, the sheet reopens with its saved state and Reset turns them back on.
    ///
    /// - Throws: A missing Filter action, switches that do not filter, lost state or a broken Reset.
    @MainActor
    func testShopFilterSheetNarrowsOffersAndResets() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
        app.launch()
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: 15))
        SongsUITestSupport.openItemShop(in: app)
        let pulse = app.buttons["fst.shop.song.fixture-pulse"]
        let orbit = app.buttons["fst.shop.song.fixture-orbit"]
        let filter = app.buttons["fst.shop.filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 15))
        XCTAssertEqual(filter.label, "Filter Item Shop")

        filter.tap()
        let reset = app.buttons["fst.shop.filter.reset"]
        XCTAssertTrue(reset.waitForExistence(timeout: 10))
        reset.tap()
        app.buttons["fst.shop.filter.done"].tap()
        assertFloatingShopTool(filter, selected: false)
        filter.tap()
        let new = app.switches["fst.shop.filter.new"]
        let available = app.switches["fst.shop.filter.available"]
        let leaving = app.switches["fst.shop.filter.leavingTomorrow"]
        XCTAssertEqual(new.label, "New")
        XCTAssertEqual(available.label, "Available")
        XCTAssertEqual(leaving.label, "Leaving Tomorrow")
        for toggle in [new, available, leaving] {
            XCTAssertEqual(toggle.value as? String, "1", "\(toggle.label) did not start on")
        }
        try app.performAccessibilityAudit(for: .all)
        SongsUITestSupport.setSwitch(leaving, to: "0")
        SongsUITestSupport.record(app, name: "shop-filter-sheet-hide-leaving")
        app.buttons["fst.shop.filter.done"].tap()

        XCTAssertTrue(pulse.waitForExistence(timeout: 10))
        XCTAssertFalse(orbit.exists, "Leaving Tomorrow switched off left its offer visible")
        XCTAssertEqual(filter.value as? String, "Hiding Leaving Tomorrow")
        assertFloatingShopTool(filter, selected: true)

        filter.tap()
        XCTAssertTrue(leaving.waitForExistence(timeout: 10))
        XCTAssertEqual(leaving.value as? String, "0", "Reopened sheet lost the hidden group")
        XCTAssertEqual(new.value as? String, "1")
        SongsUITestSupport.setSwitch(new, to: "0")
        app.buttons["fst.shop.filter.done"].tap()
        // Shared centred empty state (issue #377): web-modelled copy, no Reset button.
        let empty = app.descendants(matching: .any)
            .matching(identifier: "fst.shop.filter-empty").firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["No Item Shop songs match your filters"].exists)
        XCTAssertFalse(app.buttons["Reset Filters"].exists)
        XCTAssertFalse(pulse.exists)
        XCTAssertFalse(orbit.exists)
        SongsUITestSupport.record(app, name: "shop-filter-no-matches")
        // The empty state is text on the page background (no card). The auditor flags its
        // wrapped white subtitle on the near-black gradient, so measure the composited
        // pixels for contrast issues instead, like Song Detail's band preview.
        try app.performAccessibilityAudit(for: .all) { issue in
            guard issue.auditType == .contrast, let element = issue.element else { return false }
            try SongsUITestSupport.assertHeaderContrast(element, in: app)
            return true
        }

        // The way back is the Filter button's own sheet.
        filter.tap()
        let sheetReset = app.buttons["fst.shop.filter.reset"]
        XCTAssertTrue(sheetReset.waitForExistence(timeout: 10))
        sheetReset.tap()
        if app.buttons["fst.shop.filter.done"].exists { app.buttons["fst.shop.filter.done"].tap() }
        XCTAssertTrue(pulse.waitForExistence(timeout: 10))
        XCTAssertTrue(orbit.exists)
        XCTAssertEqual(filter.value as? String, "No filters")
        assertFloatingShopTool(filter, selected: false)
    }

    /// Issue #379: the Shop's Sort sheet offers Songs' Title, Artist, Year and Duration
    /// modes with a direction, reorders the offers live, survives a relaunch and resets.
    ///
    /// - Throws: Missing modes, an order that ignores the sort, a lost choice or a broken Reset.
    @MainActor
    func testShopSortReordersOffersAndPersists() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
        app.launch()
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: 15))
        SongsUITestSupport.openItemShop(in: app)
        let pulse = app.buttons["fst.shop.song.fixture-pulse"]
        let orbit = app.buttons["fst.shop.song.fixture-orbit"]
        let sort = app.buttons["fst.shop.sort"]
        XCTAssertTrue(sort.waitForExistence(timeout: 15))
        XCTAssertTrue(orbit.waitForExistence(timeout: 15))
        XCTAssertEqual(sort.label, "Sort Item Shop")

        sort.tap()
        let reset = SongsUITestSupport.revealSheetReset(
            "fst.shop.sort.reset", cancelId: "fst.shop.sort.done", sheetName: "Shop Sort", in: app
        )
        reset.tap()
        app.buttons["fst.shop.sort.done"].tap()
        assertFloatingShopTool(sort, selected: false)
        sort.tap()
        let modes = app.buttons.matching(identifier: "fst.shop.sort.mode")
        let labels = modes.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(labels, ["Title", "Artist", "Year", "Duration"])
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "shop-sort-audit-hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        try app.performAccessibilityAudit(for: .all) { issue in
            let auditType = issue.auditType == .elementDetection
                ? "elementDetection (\(issue.auditType))"
                : "\(issue.auditType)"
            let report = (
                "SHOP_SORT_AUDIT auditType=\(auditType) "
                    + "compact=\(issue.compactDescription) "
                    + "detailed=\(issue.detailedDescription) "
                    + "element=\(issue.element?.debugDescription ?? "nil")"
            )
            print(report)
            let diagnostic = XCTAttachment(string: report + "\n\nHierarchy:\n" + app.debugDescription)
            diagnostic.name = "shop-sort-audit-issue"
            diagnostic.lifetime = .keepAlways
            self.add(diagnostic)
            return false
        }
        app.buttons["fst.shop.sort.direction.descending"].tap()
        SongsUITestSupport.record(app, name: "shop-sort-sheet-title-descending")
        app.buttons["fst.shop.sort.done"].tap()

        XCTAssertTrue(pulse.waitForExistence(timeout: 10))
        XCTAssertEqual(sort.value as? String, "Title, descending")
        assertFloatingShopTool(sort, selected: true)
        XCTAssertLessThan(pulse.frame.minY, orbit.frame.minY, "Title Z–A left Orbit first")

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_RESET_SONG_CARDS")
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_RESET_PAGE_PREFERENCES")
        app.launch()
        SongsUITestSupport.openItemShop(in: app)
        XCTAssertTrue(orbit.waitForExistence(timeout: 15))
        XCTAssertEqual(sort.value as? String, "Title, descending", "Relaunch lost the Shop sort")
        XCTAssertLessThan(pulse.frame.minY, orbit.frame.minY)

        sort.tap()
        SongsUITestSupport.revealSheetReset(
            "fst.shop.sort.reset", cancelId: "fst.shop.sort.done", sheetName: "Shop Sort", in: app
        ).tap()
        app.buttons["fst.shop.sort.done"].tap()
        XCTAssertTrue(orbit.waitForExistence(timeout: 10))
        XCTAssertEqual(sort.value as? String, "Title, ascending")
        assertFloatingShopTool(sort, selected: false)
        XCTAssertLessThan(orbit.frame.minY, pulse.frame.minY, "Reset left Title Z–A")
    }

    /// App-drawn phone tools expose selection directly; system bar items speak their value.
    @MainActor
    private func assertFloatingShopTool(_ tool: XCUIElement, selected: Bool) {
        let isDuo = (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo")
        if UIDevice.current.userInterfaceIdiom == .phone && !isDuo {
            XCTAssertEqual(tool.isSelected, selected, "\(tool.identifier) selected state")
            XCTAssertGreaterThanOrEqual(tool.frame.width, 43.5)
            XCTAssertGreaterThanOrEqual(tool.frame.height, 43.5)
        }
    }

    /// PWA parity (gap #17): compact two-line rows with the bag before the chevron,
    /// as sibling actions of one row.
    ///
    /// New rows draw no badge (issue #562, like the web), so the Leaving Tomorrow clock is
    /// the only visible status glyph and must precede its row's bag.
    ///
    /// - Throws: A tall row, a bag after the chevron slot, a lost New state or a nested
    ///   action.
    @MainActor
    func testShopRowsAreCompactWithBagBeforeChevron() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
        app.launch()
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: 15))
        SongsUITestSupport.openItemShop(in: app)
        let row = app.buttons["fst.shop.song.fixture-pulse"]
        let bag = app.links["fst.shop.external.fixture-pulse"]
        let fresh = app.descendants(matching: .any)
            .matching(identifier: "fst.shop.badge.new.fixture-pulse").firstMatch
        let leavingRow = app.buttons["fst.shop.song.fixture-orbit"]
        let leavingBag = app.links["fst.shop.external.fixture-orbit"]
        let leaving = app.descendants(matching: .any)
            .matching(identifier: "fst.shop.badge.leaving.fixture-orbit").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        XCTAssertTrue(bag.exists && bag.isHittable)
        XCTAssertTrue(fresh.exists, "The New state must stay available to VoiceOver")
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        XCTAssertLessThanOrEqual(row.frame.height, 72, "Shop row is not compact")
        XCTAssertGreaterThanOrEqual(bag.frame.width, 44)
        XCTAssertGreaterThanOrEqual(bag.frame.height, 44)
        XCTAssertTrue(leaving.exists && leavingRow.exists && leavingBag.isHittable)
        XCTAssertGreaterThan(
            leavingBag.frame.minX, leaving.frame.maxX - 1, "Leaving clock must precede the bag"
        )
        XCTAssertGreaterThan(
            row.frame.maxX - bag.frame.maxX, 16,
            "No chevron slot after the bag"
        )
        XCTAssertEqual(
            row.frame.maxX - bag.frame.maxX,
            leavingRow.frame.maxX - leavingBag.frame.maxX, accuracy: 1,
            "The invisible New state and the visible Leaving clock must not move the bag or chevron"
        )
        XCTAssertFalse(
            bag.label.contains("Synthetic Quartet"),
            "Bag must be its own action, not part of the Detail row"
        )
        SongsUITestSupport.record(app, name: "shop-compact-rows")
    }

    /// At AX5 the first realized offer has two distinct destinations, not a leftover compact bag.
    @MainActor
    func testLargeTextShopLinkSitsBelowItsSongAction() {
        continueAfterFailure = false
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL, "FST_DEBUG_ROUTE": "shop",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
        ])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue]
        app.launch()
        let row = app.buttons["fst.shop.song.fixture-orbit"]
        let links = app.links.matching(identifier: "fst.shop.external.fixture-orbit")
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        XCTAssertEqual(links.count, 1)
        let link = links.firstMatch
        XCTAssertTrue(row.isHittable && link.isHittable)
        XCTAssertTrue(link.label.contains("Fixture Orbit"))
        XCTAssertGreaterThanOrEqual(link.frame.minY, row.frame.maxY - 0.5)
        XCTAssertGreaterThanOrEqual(link.frame.height, 44)
        row.tap()
        XCTAssertTrue(app.staticTexts["Intensity"].waitForExistence(timeout: 10))
    }

    /// Empty Shop and a real service failure must never look like the same state.
    ///
    /// - Throws: Hidden empty text, silent HTTP error or unreadable Retry action.
    @MainActor
    func testPublicShopEmptyAndErrorStayDistinct() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "empty"
        app.launch()
        SongsUITestSupport.openItemShop(in: app)
        XCTAssertTrue(app.staticTexts["No songs in the Item Shop"]
            .waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Item Shop unavailable"].exists)
        SongsUITestSupport.record(app, name: "shop-genuinely-empty")
        try app.performAccessibilityAudit(for: .all)

        app.terminate()
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "error"
        app.launch()
        SongsUITestSupport.openItemShop(in: app)
        XCTAssertTrue(app.staticTexts["Item Shop unavailable"]
            .waitForExistence(timeout: 15))
        let retry = app.buttons["Retry"]
        XCTAssertTrue(retry.isHittable)
        SongsUITestSupport.record(app, name: "shop-service-error")
        try app.performAccessibilityAudit(for: .all)
    }

    /// Settings hide/highlight switches change Shop controls without losing saved values.
    ///
    /// - Throws: Badges ignoring the setting, a hidden Shop action or lost preference.
    @MainActor
    func testPublicShopSettingsHideAndHighlightPropagation() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launch()
        SongsUITestSupport.rootControl("Settings", app: app).tap()
        let hidden = app.switches["fst.settings.hide-shop"]
        ShellUITestSupport.openSettingsTopic("itemShop", showing: hidden, in: app)
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        let originalHidden = try XCTUnwrap(hidden.value as? String)
        SongsUITestSupport.setSwitch(hidden, to: "0")
        let highlights = app.switches["fst.settings.shop-highlights"]
        SongsUITestSupport.reveal(highlights, in: app, scrollingUp: true)
        let originalHighlights = try XCTUnwrap(highlights.value as? String)
        SongsUITestSupport.setSwitch(highlights, to: "1")

        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: 15))
        SongsUITestSupport.openItemShop(in: app)
        let fresh = app.descendants(matching: .any).matching(
            identifier: "fst.shop.badge.new.fixture-pulse"
        ).firstMatch
        XCTAssertTrue(fresh.waitForExistence(timeout: 15))
        SongsUITestSupport.rootControl("Settings", app: app).tap()
        SongsUITestSupport.reveal(highlights, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(highlights, to: "0")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(
            identifier: "fst.shop.external.fixture-pulse"
        ).firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(fresh.exists, "Disabled highlighting left a New badge visible")

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(hidden, to: "1")
        XCTAssertFalse(highlights.isEnabled)
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertTrue(app.staticTexts[
            "Item Shop was hidden. Returned to Songs."
        ].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["fst.songs.shop"].exists)
        SongsUITestSupport.rootControl("Settings", app: app).tap()
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(hidden, to: "0")
        SongsUITestSupport.reveal(highlights, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(highlights, to: originalHighlights)
        SongsUITestSupport.setSwitch(hidden, to: originalHidden)
    }

    /// Valid Shop offers change anonymous Songs cards and their Detail action.
    ///
    /// - Throws: Missing Shop badges, stale disabled state or an unsafe external action.
    @MainActor
    func testPublicShopMembershipDecoratesSongsAndDetail() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launch()
        SongsUITestSupport.rootControl("Settings", app: app).tap()
        let hidden = app.switches["fst.settings.hide-shop"]
        ShellUITestSupport.openSettingsTopic("itemShop", showing: hidden, in: app)
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        let originalHidden = try XCTUnwrap(hidden.value as? String)
        SongsUITestSupport.setSwitch(hidden, to: "0")
        let highlights = app.switches["fst.settings.shop-highlights"]
        SongsUITestSupport.reveal(highlights, in: app, scrollingUp: true)
        let originalHighlights = try XCTUnwrap(highlights.value as? String)
        SongsUITestSupport.setSwitch(highlights, to: "1")

        SongsUITestSupport.rootControl("Songs", app: app).tap()
        let row = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        let newBadge = app.descendants(matching: .any).matching(
            identifier: "fst.songs.shop-badge.fixture-pulse"
        ).firstMatch
        let leaving = app.descendants(matching: .any).matching(
            identifier: "fst.songs.shop-badge.fixture-orbit"
        ).firstMatch
        XCTAssertTrue(newBadge.waitForExistence(timeout: 15))
        XCTAssertTrue(leaving.exists)
        SongsUITestSupport.record(app, name: "songs-public-shop-membership")
        try app.performAccessibilityAudit(for: .all)
        row.tap()
        let official = app.descendants(matching: .any).matching(
            identifier: "fst.song-detail.shop"
        ).firstMatch
        XCTAssertTrue(official.waitForExistence(timeout: 10))
        XCTAssertTrue(official.label.contains("Item Shop"))

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        SongsUITestSupport.reveal(highlights, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(highlights, to: "0")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertTrue(official.waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any).matching(
            identifier: "fst.song-detail.shop-badge"
        ).firstMatch.exists)
        let back = app.navigationBars.buttons.matching(
            NSPredicate(format: "label == %@ OR label == %@", "Songs", "Back")
        ).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        back.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertFalse(newBadge.exists)
        XCTAssertFalse(leaving.exists)

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        SongsUITestSupport.reveal(highlights, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(highlights, to: originalHighlights)
        SongsUITestSupport.setSwitch(hidden, to: originalHidden)
    }

    /// Shop 503 is disclosed on Songs/Detail, never treated as an empty membership set.
    ///
    /// - Throws: A missing error/retry, invented Shop action or false empty-feed state.
    @MainActor
    func testShopFeedFailureAndEmptyStaySeparateFromSongs() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "shop-error"
        app.launch()
        let originallyHidden = try SongsUITestSupport.showFixtureShop(in: app)
        let row = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        let unavailable = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.shop-error").firstMatch
        XCTAssertTrue(unavailable.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["fst.songs.shop-retry"].exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(
            identifier: "fst.songs.shop-badge.fixture-pulse"
        ).firstMatch.exists)
        SongsUITestSupport.record(app, name: "songs-shop-service-unavailable")
        row.tap()
        let detailError = app.descendants(matching: .any).matching(
            identifier: "fst.song-detail.shop-error"
        ).firstMatch
        XCTAssertTrue(detailError.waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any).matching(
            identifier: "fst.song-detail.shop"
        ).firstMatch.exists)

        app.terminate()
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "shop-empty"
        app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        XCTAssertFalse(unavailable.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(
            identifier: "fst.songs.shop-badge.fixture-pulse"
        ).firstMatch.exists)
        SongsUITestSupport.openItemShop(in: app)
        XCTAssertTrue(app.staticTexts["No songs in the Item Shop"]
            .waitForExistence(timeout: 15))
        SongsUITestSupport.record(app, name: "songs-populated-shop-genuinely-empty")
        SongsUITestSupport.restoreFixtureShopVisibility(originallyHidden, in: app)
    }

    /// Prove the Songs Shop Retry text actually scales on a real iPhone.
    ///
    /// - Throws: Missing 503 action, clipped large text or unreadable rendered glyphs.
    @MainActor
    func testSongsShopRetryScalesAtLargestText() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "shop-error"
        app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
        app.launch()
        let originallyHidden = try SongsUITestSupport.showFixtureShop(in: app)
        let retry = app.buttons["fst.songs.shop-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 15))
        let normalGlyphHeight = try SongsUITestSupport.brightGlyphHeight(in: retry)
        try SongsUITestSupport.assertHeaderContrast(retry, in: app, leadingTextWidth: 220)
        SongsUITestSupport.record(app, name: "songs-shop-retry-normal-text")

        app.terminate()
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        app.launch()
        let list = app.collectionViews["fst.songs.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        SongsUITestSupport.record(app, name: "songs-shop-retry-ax5-before-scroll")
        SongsUITestSupport.revealSongsControlAboveTab(
            retry, in: list, app: app,
            failureName: "songs-shop-retry-ax5-unreachable"
        )
        let largeGlyphHeight = try SongsUITestSupport.brightGlyphHeight(in: retry)
        XCTAssertGreaterThan(
            Double(largeGlyphHeight), Double(normalGlyphHeight) * 1.35,
            "Shop Retry rendered glyphs did not grow with Dynamic Type"
        )
        try SongsUITestSupport.assertHeaderContrast(retry, in: app, leadingTextWidth: 220)
        SongsUITestSupport.record(app, name: "songs-shop-retry-accessibility-xxxlarge")
        SongsUITestSupport.restoreFixtureShopVisibility(originallyHidden, in: app)
    }

}
