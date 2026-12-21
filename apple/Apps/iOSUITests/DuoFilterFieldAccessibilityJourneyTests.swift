import XCTest

/// Accessibility of the iPhone Duo bottom "Filter Songs" field in the poses #334 changed
/// (#475, for #334).
///
/// #334 made the field (`BottomSearchField`) span the page's full bottom width in every
/// pose except a book-pose fold, where it lies on the right page clear of the fold. The
/// hosted `SongsDuoFilterFieldAccessibilityTests` pin its names, reading order and
/// column on macOS, which has no Dynamic Type and no UIKit touch targets; this journey
/// is the on-device evidence, flat in landscape, in book pose and flat in portrait, at
/// the default and the largest accessibility text size (AX5):
///
/// - one search field named "Filter Songs" in its column: across the window when flat,
///   with its standalone actions after it; on the leading page in book pose when
///   `BottomSearchFieldPlacement.bookActionSplit` fits both, or in the full row or
///   trailing page when that split does not fit;
/// - its touch target is the whole capsule: taps 21 pt above and below the text line's
///   centre and on the magnifier focus it (the text line itself is ~22 pt, taller at AX5);
/// - typed text adds "Clear Search", a 44 × 44 pt button read right after the field,
///   which empties it;
/// - the system audit (hit region, description, Dynamic Type, clipping) reports nothing
///   on the field or Clear Search;
/// - Sort and Filter follow the field as standalone 44 pt controls (page-tools R31/D22).
///
/// HIG Accessibility: iOS default control size 44×44 pt; "Provide VoiceOver descriptions
/// for all interface elements". HIG Designing for iPhone Duo: "use reserved-region APIs to
/// keep important elements clear of the center".
///
/// Runs on the iPhone Duo device type (`apple-ci` Songs Filter journeys, `duo-folded` leg;
/// locally `ios_sim.py uitest --device duo`), whose system tab bar is the
/// vertical bar, with the `DebugDuoWindow` simulation of each unfolded pose; the book fold
/// lies down the middle of the real window (`fold=<x>` in the readout). It skips on a plain
/// iPhone: there the simulation keeps the phone's horizontal tab bar over the bottom field
/// (as `GlobalSearchAccessibilityJourneyTests` notes), so its touches would land on tabs.
/// Runs against `tools/mock_service.py` (any catalogue), read from
/// `TEST_RUNNER_FST_SONGS_SCROLL_FIXTURE_URL` or the default port.
final class DuoFilterFieldAccessibilityJourneyTests: XCTestCase {
    private static let field = "fst.songs.filter-field"
    private static let clear = "fst.songs.filter-clear"
    private static let sort = "fst.songs.sort"
    private static let filterAction = "fst.songs.filter"
    /// The simulated inner-display poses, flat landscape first (the launch window).
    private static let poses = ["unfolded-landscape", "book", "unfolded-portrait"]
    /// `UIContentSizeCategory.accessibilityExtraExtraExtraLarge`.
    private static let ax5 = "UICTContentSizeCategoryAccessibilityXXXL"
    /// HIG Accessibility: the iOS minimum touch target.
    private static let minimumTarget: CGFloat = 44
    /// `BottomSearchFieldPlacement.margin` and `.minimumPageWidth`, and half
    /// `DebugDuoPose.foldHeight`.
    private static let margin: CGFloat = 16
    private static let minimumPageWidth: CGFloat = 200
    private static let foldHalfWidth: CGFloat = 12
    private static let actionGap: CGFloat = 8
    /// Offsets from the text line's centre at the edges of a 44 pt target, and onto the
    /// magnifier (the text starts 8 pt after the glyph), as `SongsChromeJourneyTests`'
    /// drawer near misses.
    private static let nearMisses: [CGVector] = [
        CGVector(dx: 0, dy: -21), CGVector(dx: 0, dy: 21),
    ]

    /// The large-catalogue fixture service's origin.
    private static var fixtureURL: String {
        ProcessInfo.processInfo.environment["FST_SONGS_SCROLL_FIXTURE_URL"] ?? "http://127.0.0.1:8765"
    }

    /// The bottom tools become reachable only when the first Songs result is revealed.
    @MainActor
    func testDuoBottomRowWaitsForSongRowsToReveal() throws {
        try XCTSkipUnless(
            (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Needs the folded Duo"
        )
        continueAfterFailure = false
        let origin = try XCTUnwrap(URL(string: Self.fixtureURL))
        XCTAssertEqual(origin.scheme, "http")
        XCTAssertEqual(origin.host, "127.0.0.1")
        defer { setSongsHold("release") }
        setSongsHold("hold")
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": Self.fixtureURL,
            "FST_DEBUG_ANONYMOUS": "1",
            "FST_DEBUG_TAB": "songs",
        ])
        app.launch()
        defer { app.terminate() }
        let spinner = app.activityIndicators["Loading songs"]
        XCTAssertTrue(spinner.waitForExistence(timeout: FestivalApp.budget(20)))
        let field = field(in: app)
        let sort = app.buttons[Self.sort]
        let filter = app.buttons[Self.filterAction]
        let card = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "fst.songs.row.")
        ).firstMatch
        for control in [field, sort, filter, card] {
            XCTAssertFalse(control.exists)
            XCTAssertFalse(control.isHittable)
        }
        setSongsHold("release")
        for control in [card, field, sort, filter] {
            XCTAssertTrue(control.waitForExistence(timeout: FestivalApp.budget(20)))
            let hittable = expectation(
                for: NSPredicate(format: "hittable == true"), evaluatedWith: control
            )
            wait(for: [hittable], timeout: FestivalApp.budget(20))
        }
        for control in [field, sort, filter] {
            XCTAssertGreaterThanOrEqual(control.frame.width, Self.minimumTarget)
            XCTAssertGreaterThanOrEqual(control.frame.height, Self.minimumTarget)
        }
        XCTAssertEqual(filter.frame.maxX, card.frame.maxX, accuracy: 0.75)
    }

    /// Sets the bounded loopback hold and waits for acknowledgement.
    @MainActor
    private func setSongsHold(_ phase: String) {
        guard let url = URL(string: "\(Self.fixtureURL)/__fixture__/hold-songs?phase=\(phase)") else {
            XCTFail("Invalid fixture URL")
            return
        }
        let done = expectation(description: "Songs fixture \(phase)")
        nonisolated(unsafe) var status: Int?
        URLSession.shared.dataTask(with: url) { _, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 5)
        XCTAssertEqual(status, 200, "Songs fixture \(phase) failed")
    }

    /// The real outer display keeps the Search button and Filter Songs level and
    /// separate. The field is one reachable search control, not a stop for its icon.
    @MainActor
    func testFoldedFilterAlignsWithSearchWithoutOverlappingTheRail() throws {
        try XCTSkipUnless((ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
                          "Needs the actual folded Duo vertical bar")
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": Self.fixtureURL, "FST_DEBUG_ANONYMOUS": "1", "FST_DEBUG_TAB": "songs",
        ])
        app.launch()
        defer { app.terminate() }
        let field = field(in: app)
        XCTAssertTrue(field.waitForExistence(timeout: FestivalApp.budget(20)))
        let search = app.buttons.matching(NSPredicate(format: "label == %@", "Search")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(field.isHittable)
        XCTAssertTrue([.searchField, .textField].contains(field.elementType))
        XCTAssertTrue([field.label, field.placeholderValue ?? ""].contains("Filter Songs"))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: Self.field).count, 1)
        XCTAssertEqual(field.frame.midY, search.frame.midY, accuracy: 3)
        XCTAssertLessThanOrEqual(field.frame.maxX, search.frame.minX)
        XCTAssertGreaterThanOrEqual(field.frame.height, Self.minimumTarget)
        XCTAssertEqual(field.frame.height, search.frame.height, accuracy: 1)
        for id in [Self.sort, Self.filterAction] {
            let action = app.buttons[id]
            XCTAssertTrue(action.isHittable, "\(id) must be reachable")
            XCTAssertGreaterThanOrEqual(action.frame.height, Self.minimumTarget)
            XCTAssertEqual(action.frame.height, field.frame.height, accuracy: 1, "\(id) height")
        }
    }

    /// Unfolding from a cold folded launch or rotating into unfolded landscape keeps the
    /// bottom Filter Songs field, Sort and Filter controls matched to the 48 pt vertical-rail
    /// Search button without latching at the 62 pt horizontal tab-bar height.
    @MainActor
    func testDuoFoldAndRotationPreserveFilterRowHeight() throws {
        try XCTSkipUnless(
            (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Needs the iPhone Duo hinge and vertical tab bar"
        )
        guard #available(iOS 27.3, *), let hinge = XCUIDevice.shared.hinge else {
            throw XCTSkip("Needs the Duo hinge API")
        }
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let originalOrientation = device.orientation
        let originalAngle = hinge.angle
        defer {
            device.orientation = originalOrientation
            hinge.angle = originalAngle
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        let env = [
            "FST_API_BASE_URL": Self.fixtureURL,
            "FST_DEBUG_ANONYMOUS": "1",
            "FST_DEBUG_TAB": "songs",
        ]

        // 1. Cold folded -> unfold after Songs and the filter row are loaded.
        device.orientation = .portrait
        hinge.angle = 0
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        let foldedApp = FestivalApp.makeApp(env)
        foldedApp.launch()
        XCTAssertTrue(field(in: foldedApp).waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertTrue(foldedApp.buttons[Self.filterAction].waitForExistence(timeout: FestivalApp.budget(10)))
        hinge.angle = .pi
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        assertUnfoldedLandscapeRow(in: foldedApp, context: "cold folded -> unfolded")
        foldedApp.terminate()

        // 2. Cold unfolded portrait -> rotate to unfolded landscape -> portrait -> landscape.
        device.orientation = .landscapeLeft
        hinge.angle = .pi
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        let rotatedApp = FestivalApp.makeApp(env)
        rotatedApp.launch()
        defer { rotatedApp.terminate() }
        XCTAssertTrue(field(in: rotatedApp).waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertTrue(rotatedApp.buttons[Self.filterAction].waitForExistence(timeout: FestivalApp.budget(10)))
        device.orientation = .portrait
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        assertUnfoldedLandscapeRow(in: rotatedApp, context: "unfolded portrait -> landscape")

        device.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        device.orientation = .portrait
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        assertUnfoldedLandscapeRow(in: rotatedApp, context: "landscape -> portrait -> landscape")
    }

    @MainActor
    private func assertUnfoldedLandscapeRow(in app: XCUIApplication, context: String) {
        let field = field(in: app)
        let sort = app.buttons[Self.sort]
        let filter = app.buttons[Self.filterAction]
        let search = app.buttons.matching(NSPredicate(format: "label == %@", "Search")).firstMatch
        for element in [field, sort, filter, search] {
            XCTAssertTrue(element.waitForExistence(timeout: FestivalApp.budget(10)), "\(context): missing \(element)")
        }
        XCTAssertTrue(field.isHittable, "\(context): Filter Songs must be hittable")
        XCTAssertTrue(sort.isHittable, "\(context): Sort must be hittable")
        XCTAssertTrue(filter.isHittable, "\(context): Filter must be hittable")
        XCTAssertGreaterThanOrEqual(field.frame.height, Self.minimumTarget, "\(context): field min target")
        XCTAssertEqual(field.frame.height, search.frame.height, accuracy: 1, "\(context): field vs search height")
        XCTAssertEqual(sort.frame.height, field.frame.height, accuracy: 1, "\(context): sort vs field height")
        XCTAssertEqual(filter.frame.height, field.frame.height, accuracy: 1, "\(context): filter vs field height")
        XCTAssertEqual(field.frame.midY, search.frame.midY, accuracy: 3, "\(context): field vs search alignment")
        XCTAssertLessThanOrEqual(field.frame.maxX, sort.frame.minX, "\(context): field before sort")
        XCTAssertLessThanOrEqual(sort.frame.maxX, filter.frame.minX, "\(context): sort before filter")
        XCTAssertLessThanOrEqual(filter.frame.maxX, search.frame.minX, "\(context): filter clear of search rail")
    }

    /// With the A–Z section index shown, the folded Duo tool row ends at the same
    /// content-column edge as the song card instead of borrowing the scrubber reserve.
    @MainActor
    func testFoldedFilterRowEndsAtTheCardEdge() throws {
        try XCTSkipUnless(
            (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Needs the folded Duo card column"
        )
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": Self.fixtureURL,
            "FST_DEBUG_ANONYMOUS": "1",
            "FST_DEBUG_TAB": "songs",
        ])
        app.launch()
        defer { app.terminate() }
        let index = app.descendants(matching: .any)["fst.songs.section-index"]
        XCTAssertTrue(index.waitForExistence(timeout: FestivalApp.budget(20)), "The A–Z index must be shown")
        let filter = app.buttons[Self.filterAction]
        XCTAssertTrue(filter.waitForExistence(timeout: FestivalApp.budget(20)))
        let card = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "fst.songs.row.")
        ).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: FestivalApp.budget(20)))
        try XCTSkipUnless(card.isHittable, "The fixture did not reveal an indexed song card")
        XCTAssertEqual(
            filter.frame.maxX,
            card.frame.maxX,
            accuracy: 0.75,
            "The trailing tool overextends the song card: \(filter.frame) vs \(card.frame)"
        )
        XCTAssertGreaterThanOrEqual(filter.frame.width, Self.minimumTarget)
        XCTAssertGreaterThanOrEqual(filter.frame.height, Self.minimumTarget)
    }

    /// The field in each unfolded pose at the default text size, then at AX5, where its
    /// target is taller than at the default size in the same pose (only a little in flat
    /// portrait, where the default is already the tab bar Search button's 62 pt).
    @MainActor
    func testFilterFieldKeepsItsColumnAtAX5DuoUnfolded() throws {
        try XCTSkipUnless(
            (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Needs the iPhone Duo device type: on an iPhone the simulated window keeps the phone tab bar over the field"
        )
        continueAfterFailure = false
        var standard: [String: CGFloat] = [:]
        let app = try launch(typeSize: nil)
        for pose in Self.poses {
            standard[pose] = try assertField(in: app, pose: pose, name: "default")
        }
        app.terminate()

        let large = try launch(typeSize: Self.ax5)
        defer { large.terminate() }
        for pose in Self.poses {
            let height = try assertField(in: large, pose: pose, name: "ax5")
            let base = try XCTUnwrap(standard[pose])
            XCTAssertGreaterThan(height, base, "\(pose): the AX5 field (\(height) pt) does not grow past \(base) pt")
        }
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// Keep typing into the same focused filter as its native row contracts and expands.
    @MainActor
    func testRealInnerFoldKeepsEditingFilterSongs() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["FST_DUO_SONGS_HINGE_TEST"] == "1"
            && (env["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"), "Requires the dedicated Duo hinge")
        guard #available(iOS 27.3, *) else { throw XCTSkip("Requires XCUIHinge") }
        let url = try XCTUnwrap(URL(string: SongsUITestSupport.fixtureURL))
        try XCTSkipUnless(url.scheme == "http" && url.host == "127.0.0.1" && url.port != nil, "Requires loopback fixtures")
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let orientation = device.orientation, originalAngle = hinge.angle
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": url.absoluteString, "FST_DEBUG_TAB": "songs", "FST_UI_TEST_CLEAR_PROFILE": "1",
        ])
        app.launchArguments += ["-fst.accessibility.reduceMotion", "NO"]
        defer { app.terminate(); device.orientation = orientation; hinge.angle = originalAngle }
        device.orientation = .portrait
        hinge.angle = .pi
        app.launch()
        let field = app.searchFields[Self.field], clear = app.buttons[Self.clear]
        let window = app.windows.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertGreaterThan(window.frame.width, window.frame.height)
        field.tap()
        field.typeText("Fi")
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        let keyboard = app.keyboards.firstMatch
        let flat = field.frame

        for (angle, insertion, expected) in [(CGFloat.pi / 2, "xt", "Fixt"), (.pi, "ure", "Fixture")] {
            hinge.angle = angle
            let book = angle < .pi
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 12) {
                abs(hinge.angle - angle) < 0.02 && (book
                    ? clear.frame.maxX < window.frame.midX && field.frame.width < flat.width - 30
                    : abs(field.frame.width - flat.width) <= 1)
            }, "The editor did not reach its \(book ? "book" : "flat") span: \(field.frame)")
            XCTAssertTrue(keyboard.exists, "The fold dismissed the keyboard")
            XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.frame.minY + 1)
            XCTAssertEqual(field.label, "Filter Songs")
            XCTAssertEqual(clear.label, "Clear Search")
            let reachable = FeedbackJourney.waitUntil(timeout: 5) { clear.isHittable }
            if !reachable { attach(app, name: "editing-clear-\(book ? "book" : "flat")") }
            XCTAssertTrue(reachable, "Clear \(clear.frame) is not reachable above the keyboard \(keyboard.frame)")
            XCTAssertGreaterThanOrEqual(clear.frame.height, Self.minimumTarget)
            XCTAssertGreaterThanOrEqual(clear.frame.width, Self.minimumTarget)
            let order = try FestivalApp.snapshotNodes(in: app) { [Self.field, Self.clear].contains($0.identifier) }
            XCTAssertEqual(order.map(\.identifier), [Self.field, Self.clear])
            // Address the app, not the field: this cannot refocus an editor lost during the fold.
            app.typeText(insertion)
            XCTAssertEqual(field.value as? String, expected)
        }
        let target = clear.frame
        clear.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap()
        let cleared = FeedbackJourney.waitUntil(timeout: 5) { !clear.exists }
        if !cleared { attach(app, name: "clear-after-typing-across-hinge") }
        XCTAssertTrue(cleared, "Tapping Clear at \(target) left '\(field.value ?? "")' in \(field.frame)")
    }
    #endif

    // MARK: - Launch

    /// Launch Songs in the simulated flat inner landscape against the fixture, with no
    /// selected player, and wait for the Filter Songs field.
    ///
    /// - Parameter typeSize: A `UIContentSizeCategory` raw value, or nil for the default.
    /// - Returns: The launched app.
    /// - Throws: A skip when the fixture never loads Songs.
    @MainActor
    private func launch(typeSize: String?) throws -> XCUIApplication {
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": Self.fixtureURL, "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_DUO_WINDOW_REMOTE": "1", "FST_DEBUG_DUO_WINDOW": Self.poses[0],
        ])
        if let typeSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", typeSize] }
        app.launch()
        guard field(in: app).waitForExistence(timeout: FestivalApp.budget(20)) else {
            app.terminate()
            throw XCTSkip("Songs showed no Filter Songs field; run tools/mock_service.py on \(Self.fixtureURL).")
        }
        return app
    }

    /// The Filter Songs field.
    @MainActor
    private func field(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: Self.field).firstMatch
    }

    // MARK: - Assertions

    /// Switch to `pose`, then require the field's name, role, column and target; type to
    /// bring Clear Search and require its name, order and target; audit both; clear.
    ///
    /// - Parameters:
    ///   - app: The running app.
    ///   - pose: A `DebugDuoWindow` raw value.
    ///   - name: Text-size label for attachments.
    /// - Returns: The field's height, in points.
    @MainActor
    @discardableResult
    private func assertField(in app: XCUIApplication, pose: String, name: String) throws -> CGFloat {
        let label = "\(pose)-\(name)"
        DuoWindowSwitch.post(pose)
        // The first reads after a pose switch come from retried app snapshots: run 2 of
        // #708 stalled 73 s in the field's live `waitForExistence` at AX5 (as #690).
        let readoutID = "fst.shell.debug.duo-window"
        let posed = { (root: XCUIElementSnapshot) in
            FestivalApp.node(readoutID, in: root)?.label.hasPrefix("\(pose) ") ?? false
        }
        let shown = try? FestivalApp.snapshot(of: app, within: FestivalApp.budget(15), until: posed)
        let readout = shown.flatMap { FestivalApp.node(readoutID, in: $0) }?.label
        XCTAssertTrue(shown.map(posed) ?? false, "never simulated \(pose): \(readout ?? "no readout")")
        let fold = readout?.components(separatedBy: " fold=").dropFirst().first.flatMap { Double($0) }
        XCTAssertEqual(fold != nil, pose == "book", "\(label): fold reported only in book pose: \(readout ?? "no readout")")
        let window = app.windows.firstMatch.frame
        let element = field(in: app)
        let sort = app.buttons[Self.sort]
        let filter = app.buttons[Self.filterAction]
        XCTAssertTrue(
            FestivalApp.waitForElement(Self.field, in: app, timeout: FestivalApp.budget(10)),
            "\(label): field missing"
        )

        // Flat poses keep the one field/action row. Book pose splits the field onto the
        // leading pane and the actions onto the trailing pane when both fit; a narrow
        // page keeps the full-width row. The helper still recognises the older
        // trailing-page placement when a measured page cannot split.
        func onRightPage(_ frame: CGRect) -> Bool {
            guard let fold else { return false }
            return frame.maxX - (CGFloat(fold) + Self.foldHalfWidth) - Self.margin >= Self.minimumPageWidth
        }
        let placed = NSPredicate { _, _ in
            let frame = element.frame
            let sharesActionRow = sort.exists && filter.exists
                && sort.frame.minX >= frame.maxX - 0.5
                && filter.frame.minX >= sort.frame.maxX - 0.5
            if fold == nil {
                return sharesActionRow && frame.minX < window.midX - 40 && filter.frame.maxX > window.midX + 40
            }
            if let fold {
                let split = sharesActionRow
                    && frame.maxX < CGFloat(fold) - Self.foldHalfWidth
                    && sort.frame.minX > CGFloat(fold) + Self.foldHalfWidth
                    && filter.frame.minX > CGFloat(fold) + Self.foldHalfWidth
                if split { return true }
                if sharesActionRow, frame.minX < CGFloat(fold) - Self.foldHalfWidth,
                   frame.maxX > CGFloat(fold) + Self.foldHalfWidth {
                    return true
                }
                if onRightPage(frame) { return frame.minX > CGFloat(fold) + 12 }
            }
            return frame.minX < window.midX - 40 && frame.maxX > window.midX + 40
        }
        let settled = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: placed, object: nil)],
                                     timeout: FestivalApp.budget(10))
        attach(app, name: label)
        XCTAssertEqual(settled, .completed, "\(label): field \(element.frame) is not in its column (window \(window), fold \(String(describing: fold)))")

        let fields = app.descendants(matching: .any).matching(identifier: Self.field)
        XCTAssertEqual(fields.count, 1, "\(label): Filter Songs fields")
        XCTAssertTrue([.searchField, .textField].contains(element.elementType), "\(label): role \(element.elementType.rawValue)")
        XCTAssertTrue([element.label, element.placeholderValue ?? ""].contains("Filter Songs"),
                      "\(label): field name '\(element.label)' / '\(element.placeholderValue ?? "")'")
        let frame = element.frame
        XCTAssertGreaterThanOrEqual(frame.height, 20, "\(label): field text line \(frame)")
        XCTAssertGreaterThanOrEqual(frame.minX, window.minX, "\(label): field \(frame) leaves the window")
        XCTAssertLessThanOrEqual(frame.maxX, window.maxX, "\(label): field \(frame) leaves the window")
        XCTAssertLessThanOrEqual(frame.maxY, window.maxY, "\(label): field \(frame) leaves the window")
        if let fold, onRightPage(frame) { XCTAssertGreaterThan(frame.minX, CGFloat(fold) + 12, "\(label): field \(frame) crosses the fold") }

        let isTopRow = pose == "unfolded-portrait"
        if isTopRow {
            XCTAssertTrue(
                app.descendants(matching: .any)["fst.songs.filter-top-row"].exists,
                "\(label): unfolded portrait should use the top filter row like slab iPhone"
            )
            XCTAssertLessThan(frame.midY, window.midY, "\(label): field \(frame) should sit in the top half of \(window)")
        } else {
            XCTAssertGreaterThan(frame.midY, window.midY, "\(label): field \(frame) should sit in the bottom half of \(window)")
            let stops = try FestivalApp.snapshotNodes(in: app) { node in
                node.identifier == Self.field || (node.elementType == .button
                    && node.identifier.hasPrefix("fst.songs.row.") && node.frame.intersects(window)
                    && node.frame.maxY <= frame.minY)
            }
            XCTAssertTrue(stops.contains { $0.identifier.hasPrefix("fst.songs.row.") }, "\(label): no exposed song rows")
            XCTAssertEqual(stops.filter { $0.identifier == Self.field }.count, 1)
            XCTAssertEqual(stops.last?.identifier, Self.field, "\(label): bottom field must follow the visible song rows")
        }

        assertStandaloneActions(app, field: element, label: label)

        try assertCapsuleTarget(app, element, label: label)

        // Typed text: Clear button appears and empties the field.
        element.tap()
        element.typeText("zq")
        let clear: XCUIElement
        if isTopRow {
            clear = element.buttons.matching(
                NSPredicate(format: "label == %@ OR label == %@", "Clear text", "Clear")
            ).firstMatch
            XCTAssertTrue(clear.waitForExistence(timeout: FestivalApp.budget(5)), "\(label): no system Clear button after typing")
        } else {
            clear = app.buttons[Self.clear]
            XCTAssertTrue(clear.waitForExistence(timeout: FestivalApp.budget(5)), "\(label): no Clear Search after typing")
            XCTAssertEqual(clear.label, "Clear Search", "\(label): Clear Search name")
            XCTAssertGreaterThanOrEqual(clear.frame.width, Self.minimumTarget, "\(label): Clear Search target \(clear.frame)")
            XCTAssertGreaterThanOrEqual(clear.frame.height, Self.minimumTarget, "\(label): Clear Search target \(clear.frame)")
            // Trailing: after the text line, or inside the trailing end when iOS reports the
            // whole capsule as the field's frame.
            XCTAssertGreaterThan(clear.frame.midX, element.frame.midX, "\(label): Clear Search \(clear.frame) is not trailing the field \(element.frame)")
            XCTAssertLessThanOrEqual(clear.frame.maxX, window.maxX, "\(label): Clear Search \(clear.frame) leaves the window")
            if let fold {
                if element.frame.maxX < CGFloat(fold) - Self.foldHalfWidth {
                    XCTAssertLessThan(clear.frame.maxX, CGFloat(fold) - Self.foldHalfWidth, "\(label): Clear Search \(clear.frame) crosses the fold")
                } else {
                    XCTAssertGreaterThan(clear.frame.minX, CGFloat(fold), "\(label): Clear Search \(clear.frame) crosses the fold")
                }
            }
            let order = try FestivalApp.snapshotNodes(in: app) { [Self.field, Self.clear].contains($0.identifier) }
                .map(\.identifier)
            XCTAssertEqual(order, [Self.field, Self.clear], "\(label): reading order \(order)")
        }
        attach(app, name: "\(label)-typed")
        // The pixel check behind the audit's accepted clipping prediction (see `audit`).
        let reading = RecognizedText.recognize(element, label: "zq", frame: element.frame)
        XCTAssertTrue(RecognizedText.showsWhole("zq", in: reading.text), "\(label): the field paints '\(reading.text ?? "")', not 'zq'")
        let line = try XCTUnwrap(reading.lineHeight, "\(label): no text line read from the field")
        XCTAssertLessThanOrEqual(line, element.frame.height, "\(label): a \(line) pt text line in a \(element.frame.height) pt field")
        try audit(app, name: label)

        clear.tap()
        let emptied = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !clear.exists }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [emptied], timeout: FestivalApp.budget(5)), .completed, "\(label): Clear did not clear")
        XCTAssertNotEqual(element.value as? String, "zq", "\(label): the field kept its text")
        element.typeText("\n")
        return frame.height
    }

    /// Sort and Filter are independent glass controls after the native field, with no
    /// joined edges and a selected semantic that does not depend on their blue fill.
    @MainActor
    private func assertStandaloneActions(
        _ app: XCUIApplication, field: XCUIElement, label: String
    ) {
        let buttons = [app.buttons[Self.sort], app.buttons[Self.filterAction]]
        for button in buttons {
            XCTAssertTrue(button.waitForExistence(timeout: FestivalApp.budget(10)),
                          "\(label): missing \(button.identifier)")
            XCTAssertTrue(button.isHittable, "\(label): \(button.identifier) is not tappable")
            XCTAssertGreaterThanOrEqual(button.frame.width, Self.minimumTarget)
            XCTAssertGreaterThanOrEqual(button.frame.height, Self.minimumTarget)
            XCTAssertFalse(button.isSelected, "\(label): \(button.identifier) started active")
            XCTAssertFalse(((button.value as? String) ?? "").isEmpty,
                           "\(label): \(button.identifier) lost its spoken value")
            XCTAssertFalse(
                button.frame.insetBy(dx: 0.5, dy: 0.5)
                    .intersects(field.frame.insetBy(dx: 0.5, dy: 0.5)),
                "\(label): \(button.identifier) touches the field"
            )
            XCTAssertGreaterThanOrEqual(
                button.frame.minX - field.frame.maxX + 0.5, Self.actionGap,
                "\(label): \(button.identifier) has no gap after the field"
            )
        }
        XCTAssertGreaterThanOrEqual(
            buttons[1].frame.minX - buttons[0].frame.maxX + 0.5, Self.actionGap,
            "\(label): Sort and Filter are joined"
        )
    }

    /// HIG Buttons: "the hit region is at least 44x44 pt". The text line is shorter than
    /// the capsule, so taps 21 pt above and below its centre and on the magnifier must
    /// focus the field; Return ends each.
    @MainActor
    private func assertCapsuleTarget(_ app: XCUIApplication, _ field: XCUIElement, label: String) throws {
        let frame = field.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        // Focus and position come from retried app snapshots, never the live field: on
        // the starved CI runner one live resolution of the field's query hung 11–93 s, so
        // a waiter polling it timed out mid-read and reported "kept focus" (#708), and a
        // live key-value read returned a cached focus after Return in book pose. Return
        // has ended editing once the field lost focus or the keyboard is gone. Snapshot
        // frames are window-relative, so the rest position is measured the same way.
        let id = Self.field
        let ended = { (root: XCUIElementSnapshot) in
            !FestivalApp.hasKeyboardFocus(id, in: root) || !FestivalApp.showsKeyboard(in: root)
        }
        let restY = try XCTUnwrap(
            FestivalApp.currentSnapshot(of: app).flatMap { FestivalApp.node(id, in: $0) },
            "\(label): no Filter Songs node in a snapshot"
        ).frame.minY
        let rests = { (root: XCUIElementSnapshot) in
            FestivalApp.node(id, in: root).map { abs($0.frame.minY - restY) <= 1 } ?? false
        }
        // iOS reports either the text line (magnifier to its left) or the whole capsule
        // (magnifier just inside its leading edge) as the field's frame.
        let magnifierX = frame.height >= Self.minimumTarget ? frame.minX + 20 : frame.minX - 18
        XCTAssertGreaterThan(magnifierX, 0, "\(label): magnifier probe off screen for \(frame)")
        let points = Self.nearMisses.map { CGPoint(x: frame.midX + $0.dx, y: frame.midY + $0.dy) }
            + [CGPoint(x: magnifierX, y: frame.midY)]
        for point in points {
            origin.withOffset(CGVector(dx: point.x, dy: point.y)).tap()
            XCTAssertTrue(
                FestivalApp.waitForKeyboardFocus(id, in: app, focused: true, timeout: FestivalApp.budget(3)),
                "\(label): Filter Songs \(frame) ignored a tap at \(point)"
            )
            // Return ends editing; a Return typed while the keyboard is still animating
            // in can be dropped, so it is sent once more, only while a snapshot still
            // shows the field focused, before failing.
            field.typeText("\n")
            var after = try? FestivalApp.snapshot(of: app, within: FestivalApp.budget(3), until: ended)
            if let root = after, ended(root) == false {
                field.typeText("\n")
            }
            if after.map(ended) != true {
                after = try? FestivalApp.snapshot(of: app, within: FestivalApp.budget(3), until: ended)
            }
            XCTAssertTrue(after.map(ended) ?? false, "\(label): Filter Songs kept focus after Return")
            let rested = try? FestivalApp.snapshot(of: app, within: FestivalApp.budget(3), until: rests)
            XCTAssertTrue(
                rested.map(rests) ?? false,
                "\(label): Filter Songs did not settle back to \(frame) after Return "
                    + "(snapshot minY \(String(describing: rested.flatMap { FestivalApp.node(id, in: $0) }?.frame.minY)), rest \(restY))"
            )
        }
    }

    /// Audit the field and Clear Search only (other regions have their own journeys).
    @MainActor
    private func audit(_ app: XCUIApplication, name: String) throws {
        let types: XCUIAccessibilityAuditType = [.hitRegion, .sufficientElementDescription, .dynamicType, .textClipped]
        var issues: [String] = []
        try SongsUITestSupport.performAuditRetryingTimeout(app, types, name: name, reset: { issues = [] }) { issue in
            guard let element = issue.element,
                  [Self.field, Self.clear, Self.sort, Self.filterAction].contains(element.identifier)
                    || element.elementType == .searchField
            else { return true }
            if issue.auditType == .textClipped, element.identifier == Self.field,
               issue.detailedDescription.contains("may be clipped at larger Dynamic Type sizes") {
                // This UIKit text-field prediction does not inspect the query; the pixel check
                // before the audit does, as SongsBottomFilterFieldJourneyTests (#710).
                XCTContext.runActivity(named: issue.detailedDescription) { _ in }
                return true
            }
            issues.append("\(issue.auditType) \(element.identifier): \(issue.compactDescription)")
            return false
        }
        XCTAssertEqual(issues, [], "\(name): audit")
    }

    /// Keep a screenshot of the current pose.
    @MainActor
    private func attach(_ app: XCUIApplication, name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "duo-filter-field-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
