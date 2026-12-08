import UIKit
import XCTest

/// Accessibility of the page tools #89 moved out of the search bar (#442, for #89).
///
/// Since D23, iPhone and iPad keep Sort and Filter in the page-tools row, separate
/// from the managed Filter Songs drawer. The iPhone Duo exception keeps Sort and Filter
/// beside its bottom `BottomSearchField`. These journeys measure production chrome that
/// hosted tests cannot reproduce:
///
/// - each tool is one named button, never part of or overlapping the field; iPhone/iPad
///   keep Sort and Filter outside the managed drawer while Duo keeps them after its bottom
///   field;
/// - the tools read in their drawn order, each a 44 × 44 pt target (HIG Buttons: "the
///   hit region is at least 44x44 pt"; a navigation-bar item's 36 pt element gets its
///   44 pt region from the bar, proven by the audit), Quick Links one round icon button
///   rather than a wide capsule;
/// - at the largest accessibility text size the same holds, with Sort and Filter still
///   separate icon-only buttons and at least 44 pt targets;
/// - the system audit (hit region, description, Dynamic Type, clipping) reports nothing
///   on the tools or the field;
/// - on iPad with a hardware keyboard, a focus stop exists, the tools stay enabled
///   and in drawn order, and ⌥⌘↓ / ⌥⌘↑ operate Quick Links.
///
/// Runs against `tools/mock_service.py --large-catalogue` (Songs' Year sort needs several
/// years for Quick Links), read from `TEST_RUNNER_FST_SONGS_SCROLL_FIXTURE_URL` or the
/// default port. iPhone and the simulated folded iPhone Duo window (default and AX5) run on
/// the CI iPhone, the iPad forms on the CI iPad, the keyboard form in its own
/// `--a11y full-keyboard-access` run (`apple-ci` journeys).
final class PageToolsSearchFieldJourneyTests: XCTestCase {
    /// One page tool: its identifier and the name VoiceOver reads.
    private struct Tool {
        let id: String
        let label: String
    }

    private static let sort = Tool(id: "fst.songs.sort", label: "Sort")
    private static let filter = Tool(id: "fst.songs.filter", label: "Filter Songs")
    private static let quickLinks = Tool(id: "fst.quick-links.open", label: "Quick Links")

    private static var isSlabPhone: Bool {
        let deviceName = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? UIDevice.current.name
        return UIDevice.current.userInterfaceIdiom == .phone && !deviceName.contains("Duo")
    }

    // MARK: - Songs

    /// Songs (Year sort) at the default text size: Sort, Filter Songs and Quick Links are
    /// separate buttons apart from the Filter Songs field.
    @MainActor
    func testSongsToolsSitApartFromTheFilterField() throws {
        continueAfterFailure = false
        let app = try launchSongs(typeSize: nil, duoWindow: nil)
        defer { app.terminate() }
        try assertToolsApartFromField(
            in: app,
            tools: Self.isSlabPhone
                ? [Self.quickLinks, Self.sort, Self.filter]
                : [Self.sort, Self.filter, Self.quickLinks],
            name: "songs-default", checksAppliedState: Self.isSlabPhone,
            alignsBottomRowWithTabBar: Self.isSlabPhone
        )
    }

    /// Songs (Year sort) at the largest accessibility text size: Sort, Filter Songs and
    /// Quick Links stay separate buttons; none joins the field.
    @MainActor
    func testSongsToolsSitApartFromTheFilterFieldAtAX5() throws {
        continueAfterFailure = false
        let app = try launchSongs(typeSize: Self.ax5, duoWindow: nil)
        defer { app.terminate() }
        try assertToolsApartFromField(
            in: app,
            tools: Self.isSlabPhone
                ? [Self.quickLinks, Self.sort, Self.filter]
                : [Self.sort, Self.filter, Self.quickLinks],
            name: "songs-ax5", checksAppliedState: Self.isSlabPhone,
            alignsBottomRowWithTabBar: Self.isSlabPhone
        )
    }

    /// iPhone Duo folded keeps its actions in the bottom Filter Songs row.
    @MainActor
    func testSongsToolsSitApartFromTheFilterFieldDuoFolded() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "The Duo window is simulated on an iPhone")
        continueAfterFailure = false
        let app = try launchSongs(typeSize: nil, duoWindow: "folded")
        defer { app.terminate() }
        try assertToolsApartFromField(
            in: app, tools: [Self.quickLinks, Self.sort, Self.filter], name: "songs-duo-folded",
            checksAppliedState: true
        )
    }

    /// The same AX5 bottom-row placement preserves targets and reading order on the
    /// opaque accessibility surface.
    @MainActor
    func testSongsToolsSitApartFromTheFilterFieldAtAX5DuoFolded() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "The Duo window is simulated on an iPhone")
        continueAfterFailure = false
        let app = try launchSongs(
            typeSize: Self.ax5, duoWindow: "folded",
            arguments: ["-fst.accessibility.lessTransparency", "YES"]
        )
        defer { app.terminate() }
        try assertToolsApartFromField(
            in: app, tools: [Self.quickLinks, Self.sort, Self.filter], name: "songs-ax5-duo-folded",
            checksAppliedState: true
        )
    }

    /// The wide Duo row keeps icon-and-label controls when there is room in the physical
    /// window. DebugDuoWindow supplies layout signals but cannot turn a 466 pt cover
    /// (or a phone viewport) into wide geometry, so that smoke run is not wide evidence.
    @MainActor
    func testSongsToolsUseLabelsInUnfoldedDuoLandscape() throws {
        #if !FST_UIKIT_PORT
        throw XCTSkip("This regression lane owns the UIKit renderer")
        #endif
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "The Duo window is simulated on an iPhone")
        continueAfterFailure = false
        let app = try launchSongs(typeSize: nil, duoWindow: "unfolded-landscape")
        defer { app.terminate() }
        let physicalWindow = app.windows.firstMatch.frame
        try XCTSkipUnless(
            physicalWindow.width >= 800 && physicalWindow.width > physicalWindow.height,
            "DebugDuoWindow does not resize the physical window; \(physicalWindow) is not wide Duo geometry"
        )
        try assertToolsApartFromField(
            in: app, tools: [Self.sort, Self.filter, Self.quickLinks], name: "songs-duo-landscape"
        )
        assertWideSongsActionsPaintTitles(in: app)
        assertWideSongsActionsKeepQueryAndClear(in: app)
    }

    /// The action's AX name is unchanged in icon-only mode; read the painted label instead.
    @MainActor
    private func assertWideSongsActionsPaintTitles(in app: XCUIApplication) {
        for (tool, title) in [(Self.sort, "Sort"), (Self.filter, "Filter")] {
            let button = app.buttons[tool.id]
            XCTAssertGreaterThan(button.frame.width, 60)
            let reading = RecognizedText.recognize(button, label: title, frame: button.frame)
            XCTAssertTrue(RecognizedText.showsWhole(title, in: reading.text), "\(tool.id) did not paint \(title)")
        }
    }

    /// Editing reserves native Clear and the query; neither can be covered by the inline tools.
    @MainActor
    private func assertWideSongsActionsKeepQueryAndClear(in app: XCUIApplication) {
        let field = SongsUITestSupport.songsSearchField(in: app)
        field.tap()
        field.typeText("Flare")
        XCTAssertEqual(field.value as? String, "Flare", "Filter Songs lost its query")
        let paintedQuery = RecognizedText.recognize(field, label: "Flare", frame: field.frame)
        XCTAssertTrue(RecognizedText.showsWhole("Flare", in: paintedQuery.text), "Filter Songs covered its query")

        let suffix = " with enough text to keep the native CaretTail visible"
        let longQuery = "Flare" + suffix
        field.typeText(suffix)
        XCTAssertEqual(field.value as? String, longQuery, "Filter Songs lost a long query")
        let paintedTail = RecognizedText.recognize(field, label: "CaretTail", frame: field.frame)
        XCTAssertTrue(
            RecognizedText.showsWhole("CaretTail", in: paintedTail.text),
            "Filter Songs covered the long-query caret tail"
        )
        let clear = app.buttons["fst.songs.filter-clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: FestivalApp.budget(5)), "Clear Search is missing while editing")
        XCTAssertTrue(clear.isHittable, "Clear Search is not hittable")
        for tool in [Self.sort, Self.filter] {
            let button = app.buttons[tool.id]
            XCTAssertTrue(button.exists && button.isHittable, "\(tool.id) disappeared while editing")
            XCTAssertFalse(
                clear.frame.insetBy(dx: 0.5, dy: 0.5).intersects(button.frame.insetBy(dx: 0.5, dy: 0.5)),
                "\(tool.id) overlaps Clear Search: \(button.frame) / \(clear.frame)"
            )
        }

        clear.tap()
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(5)) {
            let value = field.value as? String ?? ""
            return !clear.exists && (value.isEmpty || value == field.placeholderValue)
        }, "Clear Search did not empty Filter Songs")
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// A native Quick Links selection preserves the independent account group and
    /// native rail on the actual folded Duo cover.
    @MainActor
    func testFoldedSelectedRailSurvivesQuickLinksRefresh() throws {
        guard #available(iOS 27.3, *), let hinge = XCUIDevice.shared.hinge, hinge.angle < 0.05 else {
            throw XCTSkip("Requires the folded Duo cover and mock_service.py --large-catalogue")
        }
        continueAfterFailure = false
        let app = launch(
            ["FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1"],
            arguments: ["-fst.songs.sortMode", "year", "-fst.songs.sortAscending", "YES"],
            typeSize: nil, duoWindow: nil
        )
        defer { app.terminate() }
        XCTAssertEqual(app.windows.firstMatch.frame.size, CGSize(width: 466, height: 678))
        let notifications = app.buttons["fst.shell.notifications"]
        let profile = app.buttons["fst.shell.profile"]
        XCTAssertTrue(notifications.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertTrue(profile.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(notifications.isHittable && profile.isHittable)
        func railTabs(_ state: String) throws -> [XCUIElement] {
            var tabs: [XCUIElement] = []
            for title in ["Songs", "Suggestions"] {
                let matches = ShellUITestSupport.tabButtons(title, in: app)
                XCTAssertEqual(matches.count, 1, "\(state): \(title) tab count \(matches.count)")
                let tab = try XCTUnwrap(matches.first, "\(state): missing \(title) tab")
                XCTAssertTrue(tab.exists, "\(state): \(title) tab disappeared")
                tabs.append(tab)
            }
            XCTAssertTrue(tabs[0].isSelected, "\(state): Songs is no longer selected")
            XCTAssertFalse(tabs[1].isSelected, "\(state): Suggestions became selected")
            return tabs
        }
        func assertShellSurvives(_ state: String, accountsHittable: Bool) throws {
            _ = try railTabs(state)
            XCTAssertTrue(
                notifications.exists && profile.exists,
                "\(state): the account group disappeared"
            )
            if accountsHittable {
                XCTAssertTrue(
                    notifications.isHittable && profile.isHittable,
                    "\(state): the account group is not reachable"
                )
            }
        }
        let initialTabs = try railTabs("before Quick Links")
        let initialTabFrames = initialTabs.map(\.frame)
        let rail = initialTabFrames.reduce(initialTabFrames[0]) { $0.union($1) }
        XCTAssertLessThan(rail.width, rail.height, "The named tab children form a vertical rail")
        XCTAssertEqual(initialTabs[0].frame.midX, initialTabs[1].frame.midX, accuracy: 1)
        // UIKit can extend adjacent tabs' AX bounds into the gap between their icons.
        XCTAssertLessThan(initialTabs[0].frame.midY, initialTabs[1].frame.midY)

        let decade = FestivalApp.quickLinkRow("year:2010", label: "2010s", in: app)
        openQuickLinks(in: app, entry: decade)
        try assertShellSurvives("while Quick Links is open", accountsHittable: false)
        XCTAssertFalse(decade.isSelected, "The fixture must jump to a different decade")
        decade.tap()
        XCTAssertTrue(decade.waitForNonExistence(timeout: FestivalApp.budget(10)))

        let landing = app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ OR (identifier == %@ AND label == %@)",
            "fst.songs.year-section.2010", "fst.songs.section-bar", "2010s"
        )).firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
            landing.exists && app.windows.firstMatch.frame.contains(landing.frame)
        }, "Quick Links did not bring the 2010s section into view")
        try assertShellSurvives("after the active-section refresh", accountsHittable: true)
        for (before, after) in zip(initialTabFrames, try railTabs("after the active-section refresh").map(\.frame)) {
            XCTAssertEqual(after, before, "The menu changed the underlying rail geometry")
        }
        openQuickLinks(in: app, entry: decade)
        try assertShellSurvives("while reopened Quick Links is open", accountsHittable: false)
        XCTAssertTrue(decade.isSelected, "The reopened Quick Links menu lost the active section")
    }

    #if FST_UIKIT_PORT
    /// R30 on the actual folded Duo cover in landscape: the constrained native tab
    /// control exposes a hidden destination on hold, while account and contextual
    /// actions remain separate groups in the system vertical bar.
    @MainActor
    func testPhysicalFoldedLandscapeTabChooserKeepsAccountAndContextualGroups() async throws {
        let environment = ProcessInfo.processInfo.environment
        let deviceName = environment["SIMULATOR_DEVICE_NAME"] ?? UIDevice.current.name
        try XCTSkipUnless(
            environment["FST_DUO_R30_COVER_LANDSCAPE_TEST"] == "1" && deviceName.contains("Duo"),
            "Opt in on a dedicated iPhone Duo with the large-catalogue fixture"
        )
        guard #available(iOS 27.3, *) else {
            throw XCTSkip("Needs the iOS 27.3 XCUIHinge runtime")
        }
        let components = try XCTUnwrap(URLComponents(string: Self.fixtureURL))
        guard components.scheme == "http",
              components.host == "127.0.0.1" || components.host == "localhost"
        else {
            throw XCTSkip("R30 requires an explicit loopback fixture origin, got \(Self.fixtureURL)")
        }
        let fixtureReachable: Bool
        do {
            var probeComponents = components
            probeComponents.path = "/api/features"
            let (_, response) = try await URLSession.shared.data(
                from: try XCTUnwrap(probeComponents.url)
            )
            fixtureReachable = (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            fixtureReachable = false
        }
        try XCTSkipUnless(
            fixtureReachable,
            "Start tools/mock_service.py --large-catalogue at \(Self.fixtureURL)"
        )

        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge, "The dedicated Duo has no XCUIHinge")
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        let landscape = originalOrientation.isLandscape ? originalOrientation : .landscapeLeft
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": Self.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_DEBUG_TAB": "songs",
        ])
        defer {
            app.terminate()
            hinge.angle = originalAngle
            device.orientation = originalOrientation
        }

        // This is the physical cover and system orientation, never DebugDuoWindow.
        hinge.angle = 0
        device.orientation = landscape
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            abs(hinge.angle) < 0.05
                && abs(window.frame.width - 678) < 1
                && abs(window.frame.height - 466) < 1
        }, "Expected the rotated physical cover, got \(window.frame) at \(hinge.angle) rad")

        let filterField = app.descendants(matching: .any)["fst.songs.filter-field"]
        XCTAssertTrue(filterField.waitForExistence(timeout: FestivalApp.budget(15)),
                      "The named Songs filter field did not load on the cover")
        XCTAssertTrue(filterField.isHittable, "The Songs filter field is not reachable on the cover")
        filterField.tap()
        filterField.typeText("Fixture Pulse")

        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(25)) {
            song.exists && song.isHittable
        }, "The searched Fixture Pulse row did not become hittable")
        XCTAssertTrue(song.label.hasPrefix("Fixture Pulse"),
                      "The searched row names Fixture Pulse: '\(song.label)'")
        song.tap()
        XCTAssertTrue(app.descendants(matching: .any)["fst.song-detail.hero-title"]
            .waitForExistence(timeout: FestivalApp.budget(20)),
            "The production Songs row did not open Song Detail")
        try recordPhysicalR30State(
            "song-detail", in: app, hingeAngle: hinge.angle,
            detail: "Song Detail exposes page actions on the constrained cover"
        )

        let notifications = app.buttons["fst.shell.notifications"]
        let profile = app.buttons["fst.shell.profile"]
        let back = ShellUITestSupport.backButton(in: app)
        XCTAssertTrue(back.waitForExistence(timeout: FestivalApp.budget(15)),
                      "The detail has no native Back on the display edge")
        for (name, control) in [
            ("Notifications", notifications),
            ("Profile", profile),
        ] {
            XCTAssertTrue(control.waitForExistence(timeout: FestivalApp.budget(15)),
                          "\(name) is missing from the vertical bar")
            XCTAssertTrue(control.isHittable, "\(name) is not directly reachable")
        }
        XCTAssertTrue(profile.label.hasPrefix("Profile:"), "Profile reads an account name: '\(profile.label)'")
        XCTAssertTrue(notifications.label.hasPrefix("Notifications"),
                      "Notifications lost its semantic name: '\(notifications.label)'")
        XCTAssertEqual(notifications.frame.midX, profile.frame.midX, accuracy: 1,
                       "The account actions do not form one native rail")
        XCTAssertLessThan(back.frame.midY, notifications.frame.minY, "Back does not lead the vertical rail")
        let railAxis = (notifications.frame.midX + profile.frame.midX) / 2
        let accountFrames = [notifications.frame, profile.frame]
        func sharesAccountRail(_ control: XCUIElement) -> Bool {
            control.exists && control.isHittable
                && abs(control.frame.midX - railAxis) <= 2
                && window.frame.contains(control.frame)
        }
        func visibleContextualOverflow() -> XCUIElement? {
            let owned = app.buttons["fst.shell.rail.page-actions"]
            if owned.exists, owned.label == "More page actions", sharesAccountRail(owned) {
                return owned
            }
            return app.buttons.matching(identifier: "BottomOverflowBarButtonItem")
                .allElementsBoundByIndex.first {
                    $0.label == "More" && sharesAccountRail($0)
                }
        }
        var resolvedOverflow: XCUIElement?
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
            resolvedOverflow = visibleContextualOverflow()
            return resolvedOverflow != nil
        }, "No owned page-action representative or native More is on the account rail")
        let contextualMore = try XCTUnwrap(resolvedOverflow)
        XCTAssertFalse(
            contextualMore.frame == notifications.frame || contextualMore.frame == profile.frame,
            "The contextual overflow shares an account control"
        )
        XCTAssertLessThan(
            accountFrames.map(\.maxY).max() ?? 0, contextualMore.frame.minY + 1,
            "Contextual More is not below the account group"
        )

        let tabTitles = ["Songs", "Suggestions", "Compete", "Settings", "Search"]
        func hittableTabs(_ title: String) -> [XCUIElement] {
            ShellUITestSupport.tabButtons(title, in: app).filter(\.isHittable)
        }
        let selectedSong = try XCTUnwrap(
            hittableTabs("Songs").first(where: \.isSelected),
            "The physical vertical bar has no selected Songs tab"
        )
        let hiddenDestination = try XCTUnwrap(
            tabTitles.dropFirst().first(where: { hittableTabs($0).isEmpty }),
            "The landscape cover did not constrain the native tab set"
        )
        XCTAssertLessThan(
            tabTitles.filter { !hittableTabs($0).isEmpty }.count, tabTitles.count,
            "Every tab remained expanded in the constrained vertical bar"
        )
        for tab in tabTitles.flatMap(hittableTabs) {
            XCTAssertGreaterThan(
                tab.frame.minY, contextualMore.frame.maxY - 1,
                "\(tab.label) appears before the contextual group"
            )
        }
        try recordPhysicalR30State(
            "compressed-tabs", in: app, hingeAngle: hinge.angle,
            detail: "selected tab \(selectedSong.label); hidden tab \(hiddenDestination)"
        )

        func hittableAction(_ label: String, identifier: String) -> XCUIElement? {
            let matches = app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier == %@ OR label == %@ OR label BEGINSWITH %@",
                identifier, label, "\(label), "
            ))
            return matches.allElementsBoundByIndex.first(where: \.isHittable)
        }
        func nestedContextualGroup() -> XCUIElement? {
            app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier == %@ OR label == %@ OR label BEGINSWITH %@",
                "fst.shell.rail.page-actions", "More page actions", "More page actions, "
            )).allElementsBoundByIndex.first {
                $0.isHittable && $0.frame != contextualMore.frame && !sharesAccountRail($0)
            }
        }
        func exposeContextualActions() throws {
            let trigger = try XCTUnwrap(
                visibleContextualOverflow(),
                "The contextual overflow left the account rail"
            )
            trigger.tap()
            var nested: XCUIElement?
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
                if hittableAction("Paths", identifier: "fst.song-detail.paths") != nil
                    && hittableAction("Quick Links", identifier: "fst.quick-links.open") != nil {
                    return true
                }
                nested = nestedContextualGroup()
                return nested != nil
            }, "The contextual overflow exposed neither actions nor its native contextual group")
            if hittableAction("Paths", identifier: "fst.song-detail.paths") == nil
                || hittableAction("Quick Links", identifier: "fst.quick-links.open") == nil {
                let group = try XCTUnwrap(nested, "The contextual group disappeared before activation")
                group.tap()
                XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
                    hittableAction("Paths", identifier: "fst.song-detail.paths") != nil
                        && hittableAction("Quick Links", identifier: "fst.quick-links.open") != nil
                }, "The native contextual group did not expose Paths and Quick Links")
            }
        }
        func assertAccountsReachable(_ state: String) {
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
                notifications.isHittable && profile.isHittable
            }, "\(state): the account operations did not return outside More")
        }

        try exposeContextualActions()
        XCTAssertEqual([notifications.frame, profile.frame], accountFrames,
                       "Opening contextual More moved the account group")
        for (label, direct) in [("Notifications", notifications), ("Profile: Fixture Player 1", profile)] {
            let duplicates = app.descendants(matching: .any).matching(NSPredicate(
                format: "label == %@", label
            )).allElementsBoundByIndex.filter {
                $0.isHittable && $0.frame != direct.frame
            }
            XCTAssertTrue(duplicates.isEmpty, "\(label) appeared inside native contextual More")
        }
        try recordPhysicalR30State(
            "contextual-more", in: app, hingeAngle: hinge.angle,
            detail: "Paths and Quick Links are semantic actions in the page group"
        )
        let paths = try XCTUnwrap(
            hittableAction("Paths", identifier: "fst.song-detail.paths"),
            "Paths disappeared after the contextual group opened"
        )
        paths.tap()
        PathsUITestSupport.dismissKaraokeNotice(in: app)
        let closePaths = app.buttons["fst.paths.close"]
        XCTAssertTrue(closePaths.waitForExistence(timeout: FestivalApp.budget(10)))
        closePaths.tap()
        XCTAssertTrue(closePaths.waitForNonExistence(timeout: FestivalApp.budget(10)))
        assertAccountsReachable("after Paths dismissal")
        XCTAssertTrue(visibleContextualOverflow() != nil, "The contextual group did not return")

        try exposeContextualActions()
        let quickLinks = try XCTUnwrap(
            hittableAction("Quick Links", identifier: "fst.quick-links.open"),
            "Quick Links disappeared after reopening the contextual group"
        )
        quickLinks.tap()
        let duos = FestivalApp.revealQuickLinkRow(
            "band-Band_Duets", label: "Duos", in: app
        )
        XCTAssertTrue(duos.waitForExistence(timeout: FestivalApp.budget(10)),
                      "Quick Links did not expose Song Detail's Duos section")
        try recordPhysicalR30State(
            "quick-links", in: app, hingeAngle: hinge.angle,
            detail: "contextual Quick Links opened its native destination choices"
        )
        duos.tap()
        XCTAssertTrue(duos.waitForNonExistence(timeout: FestivalApp.budget(10)),
                      "Quick Links did not close after choosing Duos")
        let duosHeading = app.descendants(matching: .any)["fst.song-detail.band-header.Band_Duets"]
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
            duosHeading.exists && window.frame.intersects(duosHeading.frame)
        }, "Quick Links did not bring Duos into the painted cover")
        assertAccountsReachable("after Quick Links activation")
        try recordPhysicalR30State(
            "quick-links-activation", in: app, hingeAngle: hinge.angle,
            detail: "contextual Quick Links activated Duos and returned the rail"
        )

        // Do not name UIKit's native tab chooser or its presentation as More. The
        // selected semantic tab is the public interaction target; the destination
        // proves the chooser opened when its previously hidden native button appears.
        let holdTarget = try XCTUnwrap(
            hittableTabs("Songs").first(where: \.isSelected),
            "Songs left the selected native tab slot after closing Paths"
        )
        holdTarget.press(forDuration: 0.8)
        func nativeTabChoice(_ title: String) -> XCUIElement? {
            app.descendants(matching: .any).matching(NSPredicate(
                format: "label == %@ AND NOT (identifier BEGINSWITH %@)",
                title, "fst.shell.drawer"
            )).allElementsBoundByIndex.first(where: \.isHittable)
        }
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
            nativeTabChoice(hiddenDestination) != nil
        }, "Holding the selected \(holdTarget.label) tab exposed no \(hiddenDestination) choice")
        let tabChoice = try XCTUnwrap(nativeTabChoice(hiddenDestination),
                                      "The native chooser lost its \(hiddenDestination) choice")
        try recordPhysicalR30State(
            "held-tab-chooser", in: app, hingeAngle: hinge.angle,
            detail: "held Songs; newly hittable tab choice \(hiddenDestination)"
        )
        tabChoice.tap()
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
            hittableTabs(hiddenDestination).contains(where: \.isSelected)
        }, "The native tab chooser did not select \(hiddenDestination)")
        for (name, control) in [("Notifications", notifications), ("Profile", profile)] {
            XCTAssertTrue(control.waitForExistence(timeout: FestivalApp.budget(10)))
            XCTAssertTrue(control.isHittable, "\(name) left the rail after the tab choice")
        }
        try recordPhysicalR30State(
            "activated-tab", in: app, hingeAngle: hinge.angle,
            detail: "native tab chooser activated \(hiddenDestination)"
        )
    }
    #endif
    #endif

    // MARK: - Leaderboards (Quick Links alone)

    /// Leaderboards, the page #89 showed with a full-width Quick Links capsule: Quick
    /// Links is its only tool, one round named icon button, at the default and the
    /// largest accessibility text size.
    @MainActor
    func testLeaderboardsQuickLinksIsOneIconButton() throws {
        try assertLeaderboardsQuickLinks(duoWindow: nil)
    }

    /// The same on the folded iPhone Duo, where Quick Links is a navigation-bar button
    /// rather than a floating page tool.
    @MainActor
    func testLeaderboardsQuickLinksIsOneIconButtonDuoFolded() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "The Duo window is simulated on an iPhone")
        try assertLeaderboardsQuickLinks(duoWindow: "folded")
    }

    /// Leaderboards at the default and AX5 text sizes: Quick Links is the page's only
    /// tool, one round named icon button.
    ///
    /// - Parameter duoWindow: `DebugDuoWindow` to simulate, or nil for the device itself.
    @MainActor
    private func assertLeaderboardsQuickLinks(duoWindow: String?) throws {
        continueAfterFailure = false
        for typeSize in [nil, Self.ax5] {
            let app = launch(["FST_DEBUG_TAB": "leaderboards"], typeSize: typeSize, duoWindow: duoWindow)
            let open = app.buttons[Self.quickLinks.id]
            guard open.waitForExistence(timeout: FestivalApp.budget(20)) else {
                app.terminate()
                throw XCTSkip("Leaderboards never offered Quick Links; run tools/mock_service.py on \(Self.fixtureURL).")
            }
            try assertToolsApartFromField(
                in: app, tools: [Self.quickLinks], field: false,
                name: "leaderboards-\(typeSize == nil ? "default" : "ax5")\(duoWindow.map { "-duo-\($0)" } ?? "")"
            )
            app.terminate()
        }
    }

    // MARK: - Keyboard (iPad)

    /// iPad with a hardware keyboard (`ios_sim.py uitest --a11y full-keyboard-access`):
    /// UIKit's keyboard focus rests in the navigation bar that holds Sort, Filter Songs
    /// and Quick Links, the tools sit in that bar's focus group in drawn order with the
    /// Filter Songs field after them, and the keyboard operates Quick Links through Go ›
    /// Next / Previous Section (⌥⌘↓ / ⌥⌘↑).
    ///
    /// Needs the setting for a focus stop (the board's keyboard journey finds none without
    /// it, #473). XCUITest's Tab, arrows and Space never move or activate the simulator's
    /// keyboard focus (#461, #473, re-checked for #442), so Full Keyboard Access traversal
    /// itself stays an operator check (`.agents/design/apple/ipados.md`).
    @MainActor
    func testPageToolsAreInTheKeyboardFocusGroupAndOperable() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .pad, "The hardware-keyboard journey runs on iPad")
        continueAfterFailure = false
        let app = try launchSongs(typeSize: nil, duoWindow: nil)
        defer { app.terminate() }
        let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true"))
        let stop = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count > 0"), object: focused)
        XCTAssertEqual(XCTWaiter.wait(for: [stop], timeout: FestivalApp.budget(10)), .completed,
                       "No hardware-keyboard focus stop; run with --a11y full-keyboard-access")

        let entries = try accessibilityWalk(app)
        let tools = [Self.sort, Self.filter, Self.quickLinks]
        var indices: [Int] = []
        for tool in tools {
            let index = try XCTUnwrap(entries.indices.first { entries[$0].node.identifier == tool.id }, "\(tool.id) missing")
            XCTAssertEqual(entries[index].node.elementType, .button, "\(tool.id) role")
            XCTAssertTrue(entries[index].node.isEnabled, "\(tool.id) disabled")
            indices.append(index)
        }
        let bars = entries.indices.filter { entries[$0].node.elementType == .navigationBar }
        let bar = try XCTUnwrap(bars.first { bar in indices.allSatisfy { bar < $0 && $0 < entries[bar].end } },
                                "Sort, Filter Songs and Quick Links are not in one navigation bar")
        XCTAssertEqual(indices, indices.sorted(), "the tools' focus order is not their drawn order")
        let focusedNode = try XCTUnwrap(entries.indices.first { entries[$0].node.hasFocus }, "focus left the hierarchy")
        XCTAssertTrue(bar < focusedNode && focusedNode < entries[bar].end,
                      "keyboard focus \(entries[focusedNode].node.identifier) is outside the tools' navigation bar")
        if let field = entries.indices.first(where: { entries[$0].node.elementType == .searchField }),
           bar < field, field < entries[bar].end {
            XCTAssertGreaterThan(field, indices.last ?? field, "the Filter Songs field is focused before the tools")
        }

        // Keyboard operation: Next Section moves Quick Links on; Previous Section returns.
        let open = app.buttons[Self.quickLinks.id]
        // The section is the value, or in a system bar joined to the label (R26).
        let spoken = { "\(open.label)|\((open.value as? String) ?? "")" }
        let first = spoken()
        XCTAssertNotEqual(first, "\(Self.quickLinks.label)|", "Quick Links reads no current section")
        app.typeKey(XCUIKeyboardKey.downArrow.rawValue, modifierFlags: [.option, .command])
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in spoken() != first }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: FestivalApp.budget(10)), .completed,
                       "⌥⌘↓ left Quick Links on \(first)")
        app.typeKey(XCUIKeyboardKey.upArrow.rawValue, modifierFlags: [.option, .command])
        let back = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in spoken() == first }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: FestivalApp.budget(10)), .completed,
                       "⌥⌘↑ did not return Quick Links to \(first): \(spoken())")
    }

    // MARK: - Launch

    /// `UIContentSizeCategory.accessibilityExtraExtraExtraLarge`.
    private static let ax5 = "UICTContentSizeCategoryAccessibilityXXXL"

    /// The large-catalogue fixture service's origin.
    private static var fixtureURL: String {
        ProcessInfo.processInfo.environment["FST_SONGS_SCROLL_FIXTURE_URL"] ?? "http://127.0.0.1:8765"
    }

    /// Launch Songs in the Year sort, whose sections bring Quick Links, with no selected
    /// player.
    ///
    /// - Parameters:
    ///   - typeSize: A `UIContentSizeCategory` raw value, or nil for the default.
    ///   - duoWindow: `DebugDuoWindow` to simulate, or nil for the device itself.
    /// - Returns: The launched app, with Quick Links offered.
    /// - Throws: A skip when the fixture has a single year (Quick Links stays hidden).
    @MainActor
    private func launchSongs(
        typeSize: String?, duoWindow: String?, arguments: [String] = []
    ) throws -> XCUIApplication {
        // The argument domain sets the sort for this launch only; nothing persists.
        let app = launch(
            [:],
            arguments: ["-fst.songs.sortMode", "year", "-fst.songs.sortAscending", "YES"] + arguments,
            typeSize: typeSize, duoWindow: duoWindow
        )
        guard app.buttons[Self.quickLinks.id].waitForExistence(timeout: FestivalApp.budget(20)) else {
            app.terminate()
            throw XCTSkip("Songs' Year sort offered no Quick Links; use mock_service.py --large-catalogue.")
        }
        return app
    }

    /// Launch the app against the fixture with no selected player, waiting for a
    /// simulated Duo window when one is asked for.
    ///
    /// - Parameters:
    ///   - extra: Launch environment on top of the fixture origin and cleared profile.
    ///   - arguments: Extra launch arguments.
    ///   - typeSize: A `UIContentSizeCategory` raw value, or nil for the default.
    ///   - duoWindow: `DebugDuoWindow` to simulate, or nil for the device itself.
    /// - Returns: The launched app.
    @MainActor
    private func launch(
        _ extra: [String: String], arguments: [String] = [], typeSize: String?, duoWindow: String?
    ) -> XCUIApplication {
        var environment = ["FST_API_BASE_URL": Self.fixtureURL, "FST_UI_TEST_CLEAR_PROFILE": "1"]
        environment.merge(extra) { _, new in new }
        if let duoWindow {
            environment["FST_DEBUG_DUO_WINDOW_REMOTE"] = "1"
            environment["FST_DEBUG_DUO_WINDOW"] = duoWindow
        }
        let app = FestivalApp.makeApp(environment)
        app.launchArguments += arguments
        if let typeSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", typeSize] }
        app.launch()
        if let duoWindow {
            let readout = app.staticTexts["fst.shell.debug.duo-window"]
            let reached = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label BEGINSWITH %@", "\(duoWindow) "), object: readout
            )
            XCTAssertEqual(XCTWaiter.wait(for: [reached], timeout: FestivalApp.budget(15)), .completed,
                           "the app never simulated \(duoWindow): \(readout.exists ? readout.label : "no readout")")
        }
        return app
    }

    /// Open Quick Links directly or via the native contextual overflow, then wait for
    /// a destination rather than treating opening the overflow itself as success.
    @MainActor
    private func openQuickLinks(
        in app: XCUIApplication, entry: XCUIElement, file: StaticString = #filePath, line: UInt = #line
    ) {
        let direct = app.buttons[Self.quickLinks.id]
        let representative = app.buttons["fst.shell.rail.page-actions"]
        if direct.exists, direct.isHittable {
            direct.tap()
        } else if representative.waitForExistence(timeout: FestivalApp.budget(5)), representative.isHittable {
            representative.tap()
            if !entry.waitForExistence(timeout: FestivalApp.budget(1)) {
                let action = app.buttons.matching(
                    NSPredicate(format: "label BEGINSWITH %@", Self.quickLinks.label)
                ).firstMatch
                XCTAssertTrue(action.waitForExistence(timeout: FestivalApp.budget(5)), file: file, line: line)
                action.tap()
            }
        } else {
            ShellUITestSupport.tapToolbarItem(
                Self.quickLinks.id, overflowLabels: [Self.quickLinks.label], in: app, file: file, line: line
            )
        }
        XCTAssertTrue(entry.waitForExistence(timeout: FestivalApp.budget(10)),
                      "Quick Links did not expose its section", file: file, line: line)
    }

    // MARK: - Assertions

    /// One node of a depth-first walk of the app's accessibility snapshot.
    private struct AXEntry {
        let node: XCUIElementSnapshot
        /// Index one past this node's last descendant.
        var end: Int
    }

    /// The app's accessibility hierarchy in depth-first order, the order VoiceOver
    /// swipes through (`NavButtonHitRegionJourneyTests`, #394).
    @MainActor
    private func accessibilityWalk(_ app: XCUIApplication) throws -> [AXEntry] {
        var entries: [AXEntry] = []
        func walk(_ node: XCUIElementSnapshot) {
            let index = entries.count
            entries.append(AXEntry(node: node, end: index + 1))
            node.children.forEach(walk)
            entries[index].end = entries.count
        }
        walk(try app.snapshot())
        return entries
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator) && FST_UIKIT_PORT
    /// Saves the active physical screen and a compact semantic tree for an R30 state.
    ///
    /// - Parameters:
    ///   - name: Stable attachment phase name.
    ///   - app: The running app.
    ///   - hingeAngle: Physical hinge angle in radians.
    ///   - detail: State-specific context for the capture.
    @MainActor
    private func recordPhysicalR30State(
        _ name: String, in app: XCUIApplication, hingeAngle: CGFloat, detail: String
    ) throws {
        let window = app.windows.firstMatch.frame
        let capture = XCUIScreen.main.screenshot()
        let image = try XCTUnwrap(capture.image.cgImage, "\(name): no framebuffer")
        XCTAssertEqual(min(image.width, image.height), 1398, "\(name): cover framebuffer short edge")
        XCTAssertEqual(max(image.width, image.height), 2034, "\(name): cover framebuffer long edge")
        let screenshot = XCTAttachment(screenshot: capture)
        screenshot.name = "r30-cover-landscape-\(name)"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        let snapshot = try app.snapshot()
        var rows = [
            "angle=\(hingeAngle); window=\(window); framebuffer=\(image.width)x\(image.height)",
            detail,
        ]
        func walk(_ node: XCUIElementSnapshot, depth: Int) {
            let types: [XCUIElement.ElementType] = [.button, .navigationBar, .tabBar, .toolbar]
            let semanticLabels = ["Paths", "Quick Links", "Songs", "Suggestions", "Compete",
                                  "Settings", "Search", "More page actions"]
            if types.contains(node.elementType) || node.identifier.hasPrefix("fst.shell.")
                || node.identifier.hasPrefix("fst.song-detail.")
                || node.identifier.hasPrefix("fst.quick-links.")
                || semanticLabels.contains(node.label)
                || semanticLabels.contains(where: { node.label.hasPrefix("\($0), ") })
            {
                let value = (node.value as? String) ?? String(describing: node.value ?? "")
                rows.append(
                    "\(String(repeating: "  ", count: depth))\(node.elementType.rawValue)"
                        + " id='\(node.identifier)' label='\(node.label)' value='\(value)'"
                        + " enabled=\(node.isEnabled) frame=\(node.frame)"
                )
            }
            node.children.forEach { walk($0, depth: depth + 1) }
        }
        walk(snapshot, depth: 0)
        let accessibility = XCTAttachment(string: rows.joined(separator: "\n"))
        accessibility.name = "r30-cover-landscape-\(name)-accessibility"
        accessibility.lifetime = .keepAlways
        add(accessibility)
    }
    #endif

    /// Require `tools` to be separate, named, 44 pt buttons read in drawn order and, with
    /// `field`, apart from the Filter Songs field; then audit them.
    ///
    /// - Parameters:
    ///   - app: The running app, settled on the page.
    ///   - tools: The page's tools in reading order.
    ///   - field: Whether the page has the Filter Songs field.
    ///   - name: Attachment name for the hierarchy dump and screenshot.
    @MainActor
    private func assertToolsApartFromField(
        in app: XCUIApplication, tools: [Tool], field: Bool = true, name: String,
        checksAppliedState: Bool = false,
        alignsBottomRowWithTabBar: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        for tool in tools {
            let button = app.buttons[tool.id]
            XCTAssertTrue(button.waitForExistence(timeout: FestivalApp.budget(10)), "\(tool.id) missing",
                          file: file, line: line)
            let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: button)
            XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: FestivalApp.budget(5)), .completed,
                           "\(tool.id) not hittable", file: file, line: line)
        }
        let entries = try accessibilityWalk(app)
        func ancestors(of index: Int) -> [Int] {
            entries.indices.filter { $0 < index && index < entries[$0].end }
        }
        func describe(_ index: Int) -> String {
            let node = entries[index].node
            return "\(index) \(node.elementType.rawValue) id='\(node.identifier)' label='\(node.label)'"
                + " value='\((node.value as? String) ?? "")' \(node.frame)"
        }
        let dump = entries.indices.filter { index in
            let node = entries[index].node
            return ([.navigationBar, .tabBar, .toolbar, .button, .searchField, .textField] as [XCUIElement.ElementType])
                .contains(node.elementType) || node.identifier.hasPrefix("fst.page-tools")
        }.map(describe)
        let attachment = XCTAttachment(string: dump.joined(separator: "\n"))
        attachment.name = "page-tools-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        let screenshot = app.screenshot()
        let shot = XCTAttachment(screenshot: screenshot)
        shot.name = "page-tools-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
        let context = dump.joined(separator: "\n")

        // Each tool: exactly one named button with a 44 pt target.
        var indices: [Int] = []
        var systemBarItems: [Bool] = []
        for tool in tools {
            let matches = entries.indices.filter { entries[$0].node.identifier == tool.id }
            XCTAssertEqual(matches.count, 1, "\(tool.id) elements \(matches)\n\(context)", file: file, line: line)
            let index = try XCTUnwrap(matches.first, file: file, line: line)
            let node = entries[index].node
            XCTAssertEqual(node.elementType, .button, "\(tool.id) role", file: file, line: line)
            let inSystemBar = ancestors(of: index).contains {
                [.navigationBar, .tabBar, .toolbar].contains(entries[$0].node.elementType)
            }
            // A system bar drops an item's value, so there the tool's
            // state joins its name ("Sort, Year, ascending"; page-tools-and-nav-chrome R26,
            // `BarItemSpokenState`); the floating tools keep the bare name.
            let named = node.label == tool.label || (inSystemBar && node.label.hasPrefix("\(tool.label), "))
            XCTAssertTrue(named, "\(tool.id) name '\(node.label)'", file: file, line: line)
            if checksAppliedState && (tool.id == Self.sort.id || tool.id == Self.filter.id) {
                XCTAssertEqual(
                    node.isSelected, tool.id == Self.sort.id,
                    "\(tool.id) did not expose its independent applied state",
                    file: file, line: line
                )
                XCTAssertFalse(
                    ((node.value as? String) ?? "").isEmpty,
                    "\(tool.id) lost its spoken value", file: file, line: line
                )
            }
            // A system-bar item's element is the system's 36 pt glass shape and the
            // bar extends its hit region to 44 pt, so the `.hitRegion` audit below proves
            // it (same as Choose Profile, `NavButtonHitRegionJourneyTests`); the
            // floating tools' own circles are 44 pt elements.
            let minimum: CGFloat = inSystemBar ? 36 : 44
            XCTAssertGreaterThanOrEqual(node.frame.width, minimum, "\(tool.id) \(node.frame)", file: file, line: line)
            XCTAssertGreaterThanOrEqual(node.frame.height, minimum, "\(tool.id) \(node.frame)", file: file, line: line)
            XCTAssertFalse(ancestors(of: index).contains { entries[$0].node.elementType == .button },
                           "\(tool.id) is inside another button\n\(context)", file: file, line: line)
            indices.append(index)
            systemBarItems.append(inSystemBar)
        }
        if let open = tools.firstIndex(where: { $0.id == Self.quickLinks.id }) {
            let node = entries[indices[open]].node
            // #89: an icon-only button, not a capsule wide enough to hold its title
            // (about 110 pt with its glyph at the default size). A system bar group
            // pads its items more at larger text (55 pt on iPad at AX5), so allow 72.
            XCTAssertLessThanOrEqual(node.frame.width, 72,
                                     "Quick Links is wider than one icon button: \(node.frame)", file: file, line: line)
            // The current section is its value, or in a system bar joined to its name (R26).
            let section = (node.value as? String) ?? ""
            XCTAssertTrue(!section.isEmpty || node.label.hasPrefix("\(Self.quickLinks.label), "),
                          "Quick Links reads no current section: '\(node.label)' / '\(section)'",
                          file: file, line: line)
        }
        // Read in drawn order within each chrome surface. A real Duo's Quick Links rail
        // and Songs' bottom-row page tools are separate system traversal groups.
        for systemBar in [false, true] {
            let group = zip(indices, systemBarItems).filter { $0.1 == systemBar }.map { $0.0 }
            XCTAssertEqual(group, group.sorted(), "tools read out of order\n\(context)", file: file, line: line)
        }
        let frames = indices.map { entries[$0].node.frame }
        for (first, second) in zip(frames, frames.dropFirst()) {
            XCTAssertFalse(first.insetBy(dx: 0.5, dy: 0.5).intersects(second), "tools overlap: \(first) \(second)",
                           file: file, line: line)
            XCTAssertTrue(first.maxX <= second.minX + 0.5 || first.maxY <= second.minY + 0.5,
                          "\(first) is not before \(second)", file: file, line: line)
        }
        var audited = Set(tools.map(\.id))
        if field {
            let fields = entries.indices.filter { index in
                let node = entries[index].node
                return node.elementType == .searchField || node.identifier == "fst.songs.filter-field"
            }
            XCTAssertEqual(fields.count, 1, "Filter Songs fields \(fields)\n\(context)", file: file, line: line)
            let fieldIndex = try XCTUnwrap(fields.first, file: file, line: line)
            let fieldNode = entries[fieldIndex].node
            XCTAssertTrue(
                [fieldNode.label, fieldNode.placeholderValue ?? ""].contains("Filter Songs"),
                "field name '\(fieldNode.label)' / '\(fieldNode.placeholderValue ?? "")'", file: file, line: line
            )
            for (tool, index) in zip(tools, indices) {
                XCTAssertFalse(fieldIndex < index && index < entries[fieldIndex].end,
                               "\(tool.id) is inside the Filter Songs field\n\(context)",
                               file: file, line: line)
                XCTAssertFalse(entries[index].node.frame.intersects(fieldNode.frame),
                               "\(tool.id) \(entries[index].node.frame) overlaps the field \(fieldNode.frame)",
                               file: file, line: line)
            }
            if alignsBottomRowWithTabBar,
               let filter = tools.firstIndex(where: { $0.id == Self.filter.id }) {
                let tabBar = app.tabBars.firstMatch
                let search = tabBar.buttons.matching(
                    NSPredicate(format: "label == %@", "Search")
                ).firstMatch
                XCTAssertTrue(search.waitForExistence(timeout: FestivalApp.budget(5)),
                              "Search tab is missing", file: file, line: line)
                let tabs = tabBar.buttons.allElementsBoundByIndex.filter {
                    $0.label != "Search" && $0.isHittable
                }
                let regular = try XCTUnwrap(
                    tabs.map(\.frame).reduce(nil) { result, frame in
                        result?.union(frame) ?? frame
                    },
                    "The tab bar has no section tab", file: file, line: line
                )
                let pixels = try XCTUnwrap(
                    screenshot.image.cgImage.flatMap {
                        ChromePlatterPixels(
                            image: $0,
                            pointWidth: app.windows.firstMatch.frame.width
                        )
                    },
                    "The bottom chrome screenshot has no bitmap", file: file, line: line
                )
                func horizontalBand(_ frame: CGRect) -> CGRect {
                    frame.insetBy(dx: 0, dy: max(0, frame.height / 2 - 2))
                }
                let fieldFrame = fieldNode.frame
                let filterFrame = entries[indices[filter]].node.frame
                let fieldEdge = try XCTUnwrap(
                    pixels.paintedBoundary(
                        near: fieldFrame.minX,
                        in: horizontalBand(fieldFrame)
                    ),
                    "The Filter Songs capsule is not visible", file: file, line: line
                )
                let tabEdge = try XCTUnwrap(
                    pixels.paintedBoundary(
                        near: regular.minX,
                        in: horizontalBand(regular)
                    ),
                    "The regular tab capsule is not visible", file: file, line: line
                )
                let filterEdge = try XCTUnwrap(
                    pixels.paintedBoundary(
                        near: filterFrame.maxX,
                        in: horizontalBand(filterFrame)
                    ),
                    "The Filter circle is not visible", file: file, line: line
                )
                let searchEdge = try XCTUnwrap(
                    pixels.paintedBoundary(
                        near: search.frame.maxX,
                        in: horizontalBand(search.frame)
                    ),
                    "The Search tab circle is not visible", file: file, line: line
                )
                XCTAssertEqual(
                    fieldEdge, tabEdge, accuracy: 1,
                    "Filter Songs edge \(fieldEdge) does not paint to the tab capsule \(tabEdge)",
                    file: file, line: line
                )
                XCTAssertEqual(
                    filterEdge, searchEdge, accuracy: 1,
                    "Filter edge \(filterEdge) does not paint to the Search circle \(searchEdge)",
                    file: file, line: line
                )
                XCTAssertEqual(
                    tabBar.frame.minY - fieldNode.frame.maxY, 8, accuracy: 1,
                    "Bottom row spacing changed: field \(fieldNode.frame), tab bar \(tabBar.frame)",
                    file: file, line: line
                )
            }
            // The Duo bottom row reads Quick Links, the field, then Sort and Filter (R31).
            if !checksAppliedState, let first = indices.first, let last = indices.last {
                XCTAssertFalse(first < fieldIndex && fieldIndex < last, "the field reads between the tools\n\(context)",
                               file: file, line: line)
            }
            if !fieldNode.identifier.isEmpty { audited.insert(fieldNode.identifier) }
        }

        let types: XCUIAccessibilityAuditType = [.hitRegion, .sufficientElementDescription, .dynamicType, .textClipped]
        let handler: (XCUIAccessibilityAuditIssue) throws -> Bool = { issue in
            // Only the tools and the field; other regions have their own journeys.
            guard let element = issue.element else { return true }
            if audited.contains(element.identifier) || (field && element.elementType == .searchField) {
                if issue.auditType == .textClipped, element.identifier == "fst.songs.filter-field",
                   issue.detailedDescription.contains("may be clipped at larger Dynamic Type sizes") {
                    // SongsBottomFilterFieldJourneyTests measures the placeholder and typed query.
                    XCTContext.runActivity(named: issue.detailedDescription) { _ in }
                    return true
                }
                let detail = XCTAttachment(string: "\(element.identifier) \(element.frame): \(issue.detailedDescription)")
                detail.name = "page-tools-\(name)-audit"
                detail.lifetime = .keepAlways
                self.add(detail)
                return false
            }
            return true
        }
        do {
            try app.performAccessibilityAudit(for: types, handler)
        } catch let error as NSError
            where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
            // A long page can exceed XCTest's audit deadline on a slow host (#388): retry once.
            XCTContext.runActivity(named: "Audit \(name) did not complete in time; retrying once") { _ in }
            try app.performAccessibilityAudit(for: types, handler)
        }
    }
}
