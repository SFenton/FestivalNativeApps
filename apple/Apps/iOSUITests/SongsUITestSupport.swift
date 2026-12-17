import UIKit
import XCTest

/// Shared XCUITest helpers for the Songs, Song Detail, Item Shop and CHOpt Paths journeys.
///
/// Extracted from the legacy `FestivalMobileUITests` monolith (Wave 3 UX-test triage) so
/// `SongsJourneyTests`, `SongDetailJourneyTests` and `ShopJourneyTests` can share one copy of
/// fixture launch, native Settings/Filter/Sort scrolling and pixel-based accessibility helpers
/// without depending on another lane's test file. Namespaced under an `enum` (rather than an
/// `extension XCTestCase`) so it cannot collide with another lane's identically named helper
/// when both are extracted from the same monolith in parallel.
enum SongsUITestSupport {
    /// Loopback `tools/mock_service.py` origin for the default fixture.
    ///
    /// `apple-ci` and a manual run use `mock_service.py`'s default port; a lane whose port
    /// 8765 is taken serves its own mock and passes it as `TEST_RUNNER_FST_FIXTURE_URL`.
    static var fixtureURL: String {
        ProcessInfo.processInfo.environment["FST_FIXTURE_URL"] ?? "http://127.0.0.1:8765"
    }

    /// Returns a Duo screenshot upright in the measured window's coordinate system.
    /// The physical inner landscape display can deliver its framebuffer a quarter turn left.
    @MainActor
    static func uprightDuoBitmap(_ screenshot: XCUIScreenshot, window: CGRect) throws -> CGImage {
        let bitmap = try XCTUnwrap(screenshot.image.cgImage)
        guard (bitmap.width > bitmap.height) != (window.width > window.height) else { return bitmap }
        let size = CGSize(width: bitmap.height, height: bitmap.width)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: bitmap, scale: 1, orientation: .right).draw(in: CGRect(origin: .zero, size: size))
        }
        return try XCTUnwrap(image.cgImage)
    }

    /// Start each fixture journey without a previously selected app profile.
    ///
    /// - Returns: Native app launcher that clears only the Debug selected-identity key.
    @MainActor
    static func fixtureApp() -> XCUIApplication {
        FestivalApp.makeApp([
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
        ])
    }

    /// Whether a snapshot node is a Songs row (`fst.songs.row.<song id>`), for
    /// ``FestivalApp/snapshotNodes(in:where:)``.
    ///
    /// - Parameter node: A snapshot node.
    /// - Returns: `true` for a Songs row button.
    static func isSongsRow(_ node: XCUIElementSnapshot) -> Bool {
        node.elementType == .button && node.identifier.hasPrefix("fst.songs.row.")
    }

    /// The first Songs rows of one snapshot, each bound to its identifier rather than its
    /// index, so tapping or measuring it later reaches that row even after the lazy list
    /// recycles cells (#572).
    ///
    /// - Parameters:
    ///   - app: Songs.
    ///   - limit: How many rows to return, in list order.
    /// - Returns: Up to `limit` rows; empty when the snapshot fails.
    @MainActor
    static func songsRows(in app: XCUIApplication, limit: Int) -> [XCUIElement] {
        let nodes = (try? FestivalApp.snapshotNodes(in: app, where: isSongsRow)) ?? []
        return nodes.prefix(limit).map { app.buttons[$0.identifier] }
    }
    /// Choose the source's icons-off variant for tests of numeric score metadata.
    ///
    /// - Parameter app: Launched fixture app before selecting an account.
    @MainActor
    static func showSelectedScoreMetadata(in app: XCUIApplication) {
        rootControl("Settings", app: app).tap()
        let icons = app.switches["fst.settings.show-instrument-icons"]
        ShellUITestSupport.openSettingsTopic("appSettings", showing: icons, in: app)
        XCTAssertTrue(icons.waitForExistence(timeout: 10))
        XCTAssertTrue(icons.isEnabled)
        reveal(icons, in: app, scrollingUp: false)
        setSwitch(icons, to: "0")
        rootControl("Songs", app: app).tap()
    }

    /// Read each status as an exact instrument/meaning pair, not a row substring.
    ///
    /// - Parameters:
    ///   - songId: Synthetic catalogue key whose chip group is currently shown.
    ///   - app: Foreground Songs fixture after the player score settles.
    /// - Returns: Source-ordered spoken entries with no Pro Drums/Drums ambiguity.
    @MainActor
    static func chipEntries(for songId: String, in app: XCUIApplication) -> [String] {
        let chips = app.descendants(matching: .any).matching(
            identifier: "fst.songs.instrument-status.\(songId)"
        ).firstMatch
        XCTAssertTrue(chips.waitForExistence(timeout: 10))
        let entries = chips.label.components(separatedBy: "; ")
        XCTAssertFalse(entries.contains(where: \.isEmpty))
        return entries
    }

    /// Address one score field without matching similarly named metadata or chart chips.
    ///
    /// - Parameters:
    ///   - key: Source-ordered field kind, such as score or intensity.
    ///   - songId: Synthetic catalogue key, defaulting to the paired player fixture.
    ///   - app: Foreground fixture app showing the selected Songs destination.
    /// - Returns: Exact visible per-song accessibility element.
    @MainActor
    static func metadataElement(
        _ key: String, songId: String = "fixture-pulse", in app: XCUIApplication
    ) -> XCUIElement {
        app.descendants(matching: .any).matching(
            identifier: "fst.songs.metadata.\(key).\(songId)"
        ).firstMatch
    }

    /// Reach one synthetic player from a fresh profile sheet without selecting it.
    ///
    /// A search result dismisses the sheet and pushes the real `AppRoute.player`
    /// destination onto the presenting tab (`ProfileSelectionSheet.swift`'s
    /// dismiss-then-push flow), so this waits for `fst.player.available` on that pushed
    /// page and requires its title to name `accountId`'s fixture player (the wrong-account
    /// bug pushed every result, leaving the last on top). Pair with
    /// ``selectViewedPlayer(in:)`` to select and return to the presenting tab.
    ///
    /// - Parameters:
    ///   - accountId: Fixture search result key.
    ///   - query: Source-like player name or state to type.
    ///   - app: Already launched native fixture app on Songs.
    @MainActor
    static func viewFixturePlayer(
        _ accountId: String, query: String, in app: XCUIApplication
    ) {
        let action = app.buttons["fst.shell.profile"]
        XCTAssertTrue(action.waitForExistence(timeout: 10))
        action.tap()
        let search = app.searchFields.matching(NSPredicate(format: "placeholderValue == %@", "Search players or bands")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText(query + "\n")
        let result = app.buttons["fst.profile.result.\(accountId)"]
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        for _ in 0..<5 {
            if result.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(result.isHittable, "Player result stayed outside the visible sheet")
        result.tap()
        XCTAssertTrue(
            playerPage(in: app).waitForExistence(timeout: 10),
            "Pushed player page never replaced search results: "
                + "\(app.staticTexts.allElementsBoundByIndex.prefix(14).map(\.label))"
        )
        assertPlayerTitle(fixtureDisplayNames[accountId] ?? accountId, in: app)
    }

    /// The loaded Player Profile page (its scroll content), on whichever route.
    ///
    /// - Parameter app: Running app.
    /// - Returns: The page element; it exists only while a profile is shown.
    @MainActor
    static func playerPage(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["fst.player.available"]
    }

    /// Require the shown Player Profile page's navigation title to be `displayName`.
    ///
    /// The page has no name chip (issue #97): the large navigation title names the
    /// player, and SwiftUI exposes it as the navigation bar's identifier.
    ///
    /// - Parameters:
    ///   - displayName: Expected player name.
    ///   - app: App on a Player Profile page.
    @MainActor
    static func assertPlayerTitle(
        _ displayName: String, in app: XCUIApplication,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(
            app.navigationBars[displayName].waitForExistence(timeout: 10),
            "Viewed \(app.navigationBars.allElementsBoundByIndex.map(\.identifier)) instead of \(displayName)",
            file: file, line: line
        )
    }

    /// Display names `tools/mock_service.py` returns for its search fixtures.
    private static let fixtureDisplayNames = [
        "fixture-player-1": "Fixture Player 1",
        "fixture-player-2": "Fixture Player 2",
        "fixture-edge": "Fixture Edge Player",  // contracts/fixtures/metadata-edge.json
    ]

    /// Select (or switch to) the player page ``viewFixturePlayer(_:query:in:)`` just
    /// pushed, then return to the presenting tab root. The sheet was already
    /// dismissed before the push (dismiss-then-push), so there is no sheet to close.
    ///
    /// - Parameter app: Foreground fixture app on the pushed Player Profile page.
    @MainActor
    static func selectViewedPlayer(in app: XCUIApplication) {
        let select = profileSelectionAction(in: app)
        XCTAssertTrue(select.waitForExistence(timeout: 10))
        select.tap()
        let switchConfirm = app.buttons["Switch Profile"]
        if switchConfirm.waitForExistence(timeout: 2) {
            switchConfirm.tap()
        }
        // Selection may return to Songs automatically. Otherwise use the presenting
        // stack's native Back, including the folded Duo's rail.
        if !playerPage(in: app).waitForNonExistence(timeout: 5) {
            let back = ShellUITestSupport.backButton(in: app)
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            back.tap()
        }
        XCTAssertTrue(app.buttons["fst.shell.profile"].waitForExistence(timeout: 10))
    }

    /// The viewed player's identity action, in either the header or the Duo rail.
    @MainActor
    static func profileSelectionAction(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "identifier IN %@", ["fst.player.select", "fst.player.select.rail"]
        )).firstMatch
    }

    /// Remove only the app's selected identity through its own confirmation action.
    ///
    /// Deselect lives in the hamburger drawer (the player page has no Deselect button
    /// since operator batch 7): open the drawer from the Songs root, tap Deselect and
    /// confirm.
    ///
    /// - Parameter app: Foreground app with a selected player.
    /// - Throws: Missing accessible confirmation or stale selection.
    @MainActor
    static func deselectFixturePlayer(in app: XCUIApplication) throws {
        let songs = rootControl("Songs", app: app)
        if songs.waitForExistence(timeout: 5) { songs.tap() }
        ShellUITestSupport.tapToolbarItem("fst.shell.drawer.open", overflowLabels: ["Menu", "Open Navigation"], in: app)
        let deselectID = "fst.shell.drawer.deselect-profile"
        let deselect = app.buttons[deselectID]
        XCTAssertTrue(deselect.waitForExistence(timeout: 10))
        deselect.tap()
        let confirmed = try XCTUnwrap(
            app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Deselect Profile", deselectID))
                .allElementsBoundByIndex.first(where: \.isHittable)
        )
        confirmed.tap()
        XCTAssertTrue(deselect.waitForNonExistence(timeout: FestivalApp.budget(10)), "The drawer did not close after deselecting")
    }

    /// Refresh the Songs toolbar after a drawer deselection.
    ///
    /// Deselecting from the drawer used to leave the Songs toolbar stale until the
    /// page reappeared (an unselected tab root took the page-tools front; fixed in
    /// #487 by `pageToolsScope(inSelectedTab:)`). Older journeys still visit another
    /// tab and return; `SongsDeselectAccessibilityJourneyTests` deliberately does not.
    ///
    /// - Parameter app: Foreground app on the Songs root.
    @MainActor
    static func reshowSongsToolbar(in app: XCUIApplication) {
        rootControl("Leaderboards", app: app).tap()
        rootControl("Songs", app: app).tap()
        _ = app.buttons["fst.songs.sort"].waitForExistence(timeout: 10)
    }

    /// Open Shop from the leading hamburger drawer.
    ///
    /// The standalone Songs toolbar Shop button (`fst.songs.shop`) was removed when
    /// Item Shop moved into the shared drawer (`.agents/pages/shop/ios.md`: "Entry:
    /// the leading drawer"); this opens `fst.shell.drawer.open` and taps the drawer's
    /// `fst.shell.drawer.shop` row instead.
    ///
    /// - Parameter app: Fixture app on any root destination with the shared drawer.
    @MainActor
    static func openItemShop(in app: XCUIApplication) {
        let drawerOpen = app.buttons["fst.shell.drawer.open"]
        XCTAssertTrue(drawerOpen.waitForExistence(timeout: 10))
        drawerOpen.tap()
        let shop = app.buttons["fst.shell.drawer.shop"]
        XCTAssertTrue(
            shop.waitForExistence(timeout: 10),
            "Shop drawer row missing; visible buttons: "
                + "\(app.buttons.allElementsBoundByIndex.prefix(16).map(\.label))"
        )
        shop.tap()
    }

    /// Keep fixture Shop status independent of another test's saved Hide setting.
    ///
    /// - Parameter app: Running synthetic Songs app with a reachable Settings tab.
    /// - Returns: Original Hide Shop switch value to restore after the journey.
    /// - Throws: An unreadable native Settings switch.
    @MainActor
    static func showFixtureShop(in app: XCUIApplication) throws -> String {
        rootControl("Settings", app: app).tap()
        let hidden = app.switches["fst.settings.hide-shop"]
        ShellUITestSupport.openSettingsTopic("itemShop", showing: hidden, in: app)
        reveal(hidden, in: app, scrollingUp: true)
        let original = try XCTUnwrap(hidden.value as? String)
        setSwitch(hidden, to: "0")
        rootControl("Songs", app: app).tap()
        return original
    }

    /// Restore only the fixture Shop visibility preference after observing rows.
    ///
    /// - Parameters:
    ///   - original: Switch value captured before this synthetic journey.
    ///   - app: Running app with the native Settings tab.
    @MainActor
    static func restoreFixtureShopVisibility(
        _ original: String, in app: XCUIApplication
    ) {
        rootControl("Settings", app: app).tap()
        let hidden = app.switches["fst.settings.hide-shop"]
        ShellUITestSupport.openSettingsTopic("itemShop", showing: hidden, in: app)
        reveal(hidden, in: app, scrollingUp: true)
        setSwitch(hidden, to: original)
    }

    /// Open the native Filter through platform toolbar overflow.
    ///
    /// - Parameter app: Fixture app with a selected Songs profile or a saved filter.
    /// - Returns: The accessible action that launched the presented sheet.
    @MainActor
    static func openFilterSheet(in app: XCUIApplication) -> XCUIElement {
        let filter = app.buttons["fst.songs.filter"]
        ShellUITestSupport.tapToolbarItem(
            "fst.songs.filter", overflowLabels: ["Filter", "Filter Songs"], in: app
        )
        XCTAssertTrue(
            app.descendants(matching: .any).matching(
                identifier: "fst.songs.filter.form"
            ).firstMatch.waitForExistence(timeout: 10)
        )
        XCTAssertTrue(app.buttons["fst.songs.filter.done"].waitForExistence(timeout: 10))
        return filter
    }

    /// Open the Filter sheet at its root.
    ///
    /// - Parameter app: Fixture app showing Songs with the Item Shop visible.
    @MainActor
    static func openSongsFilter(in app: XCUIApplication) {
        _ = openFilterSheet(in: app)
    }

    /// Open the Item Shop filter page or disclosure.
    ///
    /// - Parameter app: Fixture app showing Songs with the Item Shop visible.
    @MainActor
    static func openShopFilter(in app: XCUIApplication) {
        openSongsFilter(in: app)
        #if FST_UIKIT_PORT
        openFilterSubpage(
            "fst.songs.filter.shop", title: "Item Shop", in: app
        )
        #else
        let group = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.filter.shop").firstMatch
        _ = revealFilterOption(group, in: app)
        if group.value as? String != "Expanded" { group.tap() }
        #endif
        let unavailable = app.switches["fst.songs.filter.shop-unavailable"]
        _ = revealFilterOption(unavailable, in: app)
    }

    /// Push a Filter Songs drill-down page from the root.
    ///
    /// - Parameters:
    ///   - id: Root navigation row identifier.
    ///   - title: Navigation title announced on the pushed page.
    ///   - app: Foreground Filter Songs sheet.
    @MainActor
    static func openFilterSubpage(
        _ id: String, title: String, in app: XCUIApplication
    ) {
        if app.navigationBars[title].exists { return }
        returnToFilterRoot(in: app)
        let row = app.descendants(matching: .any).matching(identifier: id).firstMatch
        _ = revealFilterOption(row, identifier: id, in: app)
        if !app.navigationBars[title].exists {
            row.tap()
        }
        XCTAssertTrue(
            app.navigationBars[title].waitForExistence(timeout: 10),
            "\(title) sub-page did not push"
        )
    }

    /// Return from a Filter Songs sub-page to its sticky-section root.
    ///
    /// - Parameter app: Foreground Filter Songs sheet.
    @MainActor
    static func returnToFilterRoot(in app: XCUIApplication) {
        if app.navigationBars["Filter Songs"].exists { return }
        let back = app.navigationBars.buttons["BackButton"].firstMatch
        let railBack = ShellUITestSupport.backButton(in: app)
        if back.exists {
            back.tap()
        } else if railBack.exists {
            railBack.tap()
        } else {
            app.navigationBars.firstMatch.buttons.firstMatch.tap()
        }
        XCTAssertTrue(app.navigationBars["Filter Songs"].waitForExistence(timeout: 10))
    }

    /// Close Filter Songs from either its root or a one-level UIKit sub-page.
    ///
    /// - Parameter app: Foreground Filter Songs sheet.
    @MainActor
    static func closeFilterSheet(in app: XCUIApplication) {
        #if FST_UIKIT_PORT
        returnToFilterRoot(in: app)
        #endif
        let close = app.buttons["fst.songs.filter.done"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10))
    }

    /// Select a Songs instrument in the icon selector, including folded compact mode.
    ///
    /// - Parameters:
    ///   - raw: `Instrument.rawValue`.
    ///   - app: Foreground Filter Songs root.
    @MainActor
    static func selectFilterInstrument(_ raw: String, in app: XCUIApplication) {
        returnToFilterRoot(in: app)
        let direct = app.buttons["fst.songs.filter.instrument.\(raw)"]
        if direct.waitForExistence(timeout: 2) {
            revealFilterOption(direct, in: app).tap()
            return
        }
        let centre = app.buttons["fst.songs.filter.instrument.centre"]
        let next = app.buttons["fst.songs.filter.instrument.next"]
        let labels = [
            "Solo_Guitar": "Lead", "Solo_Bass": "Bass", "Solo_Drums": "Drums",
            "Solo_Vocals": "Tap Vocals", "Solo_PeripheralGuitar": "Pro Lead",
            "Solo_PeripheralBass": "Pro Bass", "Solo_PeripheralVocals": "Karaoke",
            "Solo_PeripheralCymbals": "Pro Drums + Cymbals",
            "Solo_PeripheralDrums": "Pro Drums",
        ]
        let expected = labels[raw] ?? raw
        XCTAssertTrue(centre.waitForExistence(timeout: 10), "Compact instrument selector is missing")
        for _ in 0..<labels.count {
            if centre.label == expected { break }
            next.tap()
        }
        centre.tap()
    }

    /// Scroll the native Filter Form until a score control clears its pinned actions.
    ///
    /// - Parameters:
    ///   - element: Named global switch, chart disclosure or chart switch.
    ///   - identifier: Known identifier when the control has not yet been rendered.
    ///   - app: Active fixture app with the full-height native Filter Form.
    /// - Returns: A visibly hittable control above the Cancel/Apply footer.
    @MainActor
    static func revealFilterOption(
        _ element: XCUIElement, identifier: String? = nil, in app: XCUIApplication
    ) -> XCUIElement {
        #if FST_UIKIT_PORT
        let subpage = filterSubpage(for: identifier ?? element.identifier)
        if let subpage, !app.navigationBars[subpage.title].exists {
            openFilterSubpage(subpage.row, title: subpage.title, in: app)
        } else if app.navigationBars["Filter Songs"].exists == false, subpage == nil {
            returnToFilterRoot(in: app)
        }
        #endif
        let form = app.descendants(matching: .any).matching(
            identifier: "fst.songs.filter.form"
        ).firstMatch
        let sheetNavigation = app.navigationBars.firstMatch
        XCTAssertTrue(
            form.exists && sheetNavigation.exists,
            "Missing Filter Form or sheet navigation: "
                + "\(app.collectionViews.allElementsBoundByIndex.prefix(4).map(\.identifier))"
        )
        for _ in 0..<12 {
            if element.isHittable && element.frame.maxY <= sheetVisibleBottom(in: app) { break }
            form.swipeUp()
        }
        XCTAssertTrue(
            element.isHittable && element.frame.maxY <= sheetVisibleBottom(in: app),
            "\(element.identifier) is not reachable above the Filter footer"
        )
        return element
    }

    /// Resolves a legacy filter option identifier to its new drill-down page.
    private static func filterSubpage(
        for identifier: String
    ) -> (row: String, title: String)? {
        let roots = [
            ("year", "Year"), ("duration", "Duration"), ("shop", "Item Shop"),
            ("double-bass", "Double Bass"), ("season", "Season"),
            ("percentile", "Percentile"), ("stars", "Stars"), ("intensity", "Intensity"),
        ]
        for (id, title) in roots {
            let root = "fst.songs.filter.\(id)"
            if identifier == root { continue }
            if identifier.hasPrefix(root + ".") { return (root, title) }
        }
        if identifier.hasPrefix("fst.songs.filter.score.global.") {
            return ("fst.songs.filter.score.global", "All Enabled Charts")
        }
        if identifier.hasPrefix("fst.songs.filter.score.chart.")
            || identifier.hasPrefix("fst.songs.filter.score.instrument.") {
            return ("fst.songs.filter.score.individual", "Individual Charts")
        }
        return nil
    }

    /// Reach a short disclosure or Song row above the native tab with small drags.
    ///
    /// - Parameters:
    ///   - element: List action that may still be lazily offscreen.
    ///   - list: The loaded Songs List, not the app's outer navigation view.
    ///   - app: Fixture application supplying real visible chrome.
    ///   - failureName: Private diagnostic screenshot identifier if unreachable.
    ///   - bottomMargin: Desired gap above the tab; zero permits an edge-to-edge row.
    @MainActor
    static func revealSongsControlAboveTab(
        _ element: XCUIElement, in list: XCUIElement,
        app: XCUIApplication, failureName: String,
        bottomMargin: CGFloat = 8
    ) {
        let tabs = app.tabBars.firstMatch
        let visibleBottom = (tabs.exists
            ? tabs.frame.minY : app.windows.firstMatch.frame.maxY) - bottomMargin
        for _ in 0..<12 {
            if element.isHittable && element.frame.maxY <= visibleBottom { break }
            let above = element.exists && element.frame.maxY < list.frame.minY
            let startY: CGFloat = above ? 0.42 : 0.70
            let endY: CGFloat = above ? 0.54 : 0.58
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: startY))
                .press(
                    forDuration: 0.1,
                    thenDragTo: list.coordinate(
                        withNormalizedOffset: CGVector(dx: 0.5, dy: endY)
                    )
                )
        }
        if !element.isHittable || element.frame.maxY > visibleBottom {
            record(app, name: failureName)
        }
        XCTAssertTrue(element.isHittable, "\(element.identifier) stayed outside Songs")
        XCTAssertLessThanOrEqual(element.frame.maxY, visibleBottom)
    }

    /// Bottom of the visible sheet content: the sheets have no pinned footer any more
    /// (immediate-apply sheets with a Done button in their navigation bar).
    ///
    /// - Parameter app: Foreground app presenting a Songs sheet.
    /// - Returns: The lowest y at which a control is fully visible.
    @MainActor
    static func sheetVisibleBottom(in app: XCUIApplication) -> CGFloat {
        app.windows.firstMatch.frame.maxY - 8
    }

    /// The live `sheetVisibleBottom(in:)` read from an app snapshot already
    /// taken, for a journey that must not re-query the window on a starved runner (#695).
    ///
    /// - Parameter root: An app snapshot, from ``FestivalApp/snapshot(of:within:until:)``.
    /// - Returns: The lowest y at which a control is fully visible, or nil without a window.
    @MainActor
    static func sheetVisibleBottom(in root: XCUIElementSnapshot) -> CGFloat? {
        root.children.first { $0.elementType == .window }.map { $0.frame.maxY - 8 }
    }

    /// Scroll the modal Form until Reset is fully visible.
    ///
    /// - Parameter app: Foreground Songs Sort sheet on phone or tablet.
    /// - Returns: Hittable Reset button within the visible scroll viewport.
    @MainActor
    static func revealSortReset(in app: XCUIApplication) -> XCUIElement {
        revealSheetReset(
            "fst.songs.sort.reset", cancelId: "fst.songs.sort.done",
            sheetName: "Sort", in: app
        )
    }

    /// Keep Filter Reset entirely visible above its pinned footer at large text.
    ///
    /// - Parameter app: Native Filter sheet showing score and Shop toggles.
    /// - Returns: A fully visible, hittable Reset action.
    @MainActor
    static func revealFilterReset(in app: XCUIApplication) -> XCUIElement {
        revealFilterOption(
            app.buttons["fst.songs.filter.reset"], identifier: "fst.songs.filter.reset", in: app
        )
    }

    /// Scroll the sheet's own Form instead of skipping Reset with root gestures.
    ///
    /// - Parameters:
    ///   - identifier: Saved-sort or Shop-filter Reset action.
    ///   - cancelId: Pinned footer control defining visible content height.
    ///   - sheetName: Named native sheet for a precise failure message.
    ///   - app: Foreground fixture app presenting that sheet.
    /// - Returns: Reset once completely above the footer.
    @MainActor
    static func revealSheetReset(
        _ identifier: String, cancelId: String,
        sheetName: String, in app: XCUIApplication
    ) -> XCUIElement {
        let reset = app.buttons[identifier]
        let table = app.tables.containing(.button, identifier: identifier)
            .firstMatch
        let form = app.collectionViews[identifier.replacingOccurrences(of: ".reset", with: ".form")]
        let list = form.exists ? form : table.exists ? table : app.tables.firstMatch.exists
            ? app.tables.firstMatch : app.collectionViews.containing(
                .button, identifier: identifier
            ).firstMatch
        let footer = app.buttons[cancelId]
        XCTAssertTrue(list.exists && footer.exists)
        for _ in 0..<8 {
            if reset.isHittable && reset.frame.maxY <= sheetVisibleBottom(in: app) { break }
            list.swipeUp()
        }
        XCTAssertTrue(
            reset.isHittable && reset.frame.maxY <= sheetVisibleBottom(in: app),
            "Reset is hidden by the \(sheetName) action footer"
        )
        return reset
    }

    /// Move the public-Shop option above the sheet footer before selecting it.
    ///
    /// - Parameter app: Foreground native Songs Sort sheet.
    /// - Returns: A hittable, validated Item Shop sort row.
    @MainActor
    static func revealShopSort(in app: XCUIApplication) -> XCUIElement {
        let choice = app.buttons.matching(
            identifier: "fst.songs.sort.mode"
        ).matching(NSPredicate(format: "label == %@", "Item Shop")).firstMatch
        revealSortControl(choice, in: app)
        return choice
    }

    /// Reveal a Sort control without scrolling the Songs collection behind the sheet.
    ///
    /// - Parameters:
    ///   - control: The Sort choice or direction button.
    ///   - app: Foreground native Songs Sort sheet.
    @MainActor
    static func revealSortControl(_ control: XCUIElement, in app: XCUIApplication) {
        let table = app.tables.firstMatch
        let form = table.exists ? table : app.collectionViews.matching(
            NSPredicate(format: "identifier != %@", "fst.songs.list")
        ).firstMatch
        let footer = app.buttons["fst.songs.sort.done"]
        XCTAssertTrue(form.exists && footer.exists)
        let header = app.navigationBars["Sort Songs"]
        for _ in 0..<8 {
            let bottom = sheetVisibleBottom(in: app)
            let top = header.exists ? header.frame.maxY : form.frame.minY
            if control.isHittable && control.frame.minY >= top && control.frame.maxY <= bottom { return }
            if control.exists && control.frame.midY < top {
                form.swipeDown(velocity: .slow)
            } else {
                form.swipeUp(velocity: .slow)
            }
        }
        XCTFail("Unreachable Sort control \(control.identifier): \(control.frame)")
    }

    /// Expose the full detail pane before auditing iPad's split-view destination.
    ///
    /// - Parameter app: Foreground native Songs detail or leaderboard screen.
    @MainActor
    static func collapseSidebarOnPad(_ app: XCUIApplication) {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        let toggle = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "sidebar")
        ).firstMatch
        XCTAssertTrue(toggle.exists, "Native sidebar control is missing")
        toggle.tap()
    }

    /// Scroll the native chart until the AX5 badge clears the fixed pager.
    ///
    /// - Parameters:
    ///   - accountID: Synthetic player on the currently loaded chart page.
    ///   - fullCombo: True only for a response-proven full-combo row.
    ///   - app: Foreground chart at AccessibilityXXXL.
    /// - Returns: The visible, explicitly labeled accuracy element.
    @MainActor
    static func revealSoloAccuracy(
        _ accountID: String, fullCombo: Bool = false, app: XCUIApplication
    ) -> XCUIElement {
        let accuracy = app.staticTexts
            .matching(identifier: "fst.score.accuracy.\(accountID)")
            .matching(NSPredicate(
                format: "label == %@",
                fullCombo ? "Full combo, accuracy 98%" : "Accuracy 98%"
            ))
            .firstMatch
        revealSoloText(accuracy, in: app)
        return accuracy
    }

    /// Bring one AX5 score label above the pager and below the pinned title.
    ///
    /// - Parameters:
    ///   - element: The exact score label whose rendered text will be measured.
    ///   - app: Foreground chart with its pager loaded.
    @MainActor
    static func revealSoloText(_ element: XCUIElement, in app: XCUIApplication) {
        let table = app.tables.firstMatch
        let list = table.exists ? table : app.collectionViews.firstMatch
        XCTAssertTrue(list.exists, "Native score list is missing")
        let window = app.windows.firstMatch
        let pager = app.buttons["fst.song-leaderboard.page-next"]
        // A text child need not be independently hittable, and a badge can be reported hittable through the pager.
        let contentBottom = pager.frame.minY
        let upper = window.frame.minY + window.frame.height * 0.20
        let track = window.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: list.frame.midX - window.frame.minX, dy: (upper + contentBottom) / 2 - window.frame.minY)
        )
        for _ in 0..<10 {
            let frame = element.frame
            if !frame.isEmpty, frame.minY >= upper, frame.maxY <= contentBottom {
                return
            }
            let step: CGFloat = !frame.isEmpty && frame.minY < upper ? 90 : -90
            track.press(
                forDuration: 0.05, thenDragTo: track.withOffset(CGVector(dx: 0, dy: step)),
                withVelocity: .slow, thenHoldForDuration: 0.1
            )
        }
        XCTFail("\(element) did not clear the chart chrome: \(element.frame), \(upper)...\(contentBottom)")
    }

    /// Detect a score that clips or wraps at the largest accessibility text size.
    ///
    /// - Parameters:
    ///   - accountID: Synthetic player on the current chart page.
    ///   - rank: Visible fixture rank on this score row.
    ///   - score: Expected, formatted fixture score for the same player.
    ///   - app: Foreground chart at AccessibilityXXXL.
    @MainActor
    static func assertWholeSoloScore(
        _ accountID: String, rank: Int, score: Int, app: XCUIApplication
    ) {
        let row = app.descendants(matching: .any)
            .matching(identifier: "fst.song-leaderboard.row.\(accountID)").firstMatch
        XCTAssertTrue(row.exists)
        let rankText = row.descendants(matching: .staticText)
            .matching(NSPredicate(format: "label == %@", "#\(rank)")).firstMatch
        let scoreText = row.descendants(matching: .staticText)
            .matching(NSPredicate(format: "label == %@", score.formatted())).firstMatch
        XCTAssertTrue(rankText.exists)
        XCTAssertTrue(scoreText.exists)
        XCTAssertLessThanOrEqual(
            scoreText.frame.height, rankText.frame.height * 1.25,
            "A numeric score must remain on one line at the largest native text size"
        )
        let expected = score.formatted()
        let drawn = RecognizedText.recognize(scoreText, label: expected, frame: scoreText.frame)
        XCTAssertEqual(
            drawn.text?.filter(\.isNumber), expected.filter(\.isNumber),
            "The complete AX5 score must paint on that line: \(drawn.text ?? "unreadable")"
        )
    }

    /// Select the native sidebar on iPad or a horizontal or vertical tab on iPhone.
    ///
    /// The root tab bar never minimizes, so every tab stays directly addressable after a
    /// scroll. A vertical Duo bar is resolved through the shell's native tab buttons.
    ///
    /// - Parameters:
    ///   - name: Root section's visible label.
    ///   - app: Launched Festival fixture app.
    /// - Returns: Accessible native destination control for the current idiom.
    @MainActor
    static func rootControl(_ name: String, app: XCUIApplication) -> XCUIElement {
        if UIDevice.current.userInterfaceIdiom == .pad {
            return app.descendants(matching: .any)
                .matching(identifier: "fst.nav.\(name.lowercased())").firstMatch
        }
        let tab = app.tabBars.buttons[name]
        if tab.exists { return tab }
        if let railTab = ShellUITestSupport.tabButtons(name, in: app).first(where: \.isHittable) {
            return railTab
        }
        return tab
    }

    /// Open the Statistics destination from its tab when visible, otherwise from
    /// the selected player's Profile button.
    ///
    /// - Parameter app: Foreground app with a selected player.
    @MainActor
    static func openStatistics(in app: XCUIApplication) {
        let tab = rootControl("Statistics", app: app)
        if tab.waitForExistence(timeout: 2), tab.isHittable {
            tab.tap()
            return
        }
        let songs = rootControl("Songs", app: app)
        if songs.waitForExistence(timeout: 5), songs.isHittable { songs.tap() }
        #if FST_UIKIT_PORT
        ShellUITestSupport.tapToolbarItem("fst.shell.profile", overflowLabels: ["Profile"], in: app)
        #else
        ShellUITestSupport.tapToolbarItem("fst.shell.drawer.open", overflowLabels: ["Menu", "Open Navigation"], in: app)
        let statistics = app.buttons["fst.shell.drawer.statistics"]
        XCTAssertTrue(statistics.waitForExistence(timeout: 10), "Statistics drawer row missing")
        statistics.tap()
        #endif
    }

    /// Whether an accessibility-audit issue is the system search field's placeholder
    /// contrast near-pass (issue #92).
    ///
    /// The pinned Filter Songs field is the system `UISearchBarTextField`; iOS draws its
    /// prompt in the system `placeholderText` colour, which the audit reports as passing
    /// only at larger sizes. HIG Search fields asks for the system field, so only this
    /// issue on a search field is accepted; every other element is still audited.
    ///
    /// - Parameter issue: Issue reported by `performAccessibilityAudit`.
    /// - Returns: True to ignore the issue.
    @MainActor
    static func isSystemSearchPlaceholderContrast(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        guard issue.auditType == .contrast, let element = issue.element else { return false }
        return element.elementType == .searchField
            || issue.compactDescription.contains("UISearchBarTextField")
    }

    /// Whether an accessibility-audit issue is the system search field's own clear button
    /// hit region (issue #600).
    ///
    /// A `.searchable` field with text shows UIKit's `_UITextFieldClearButton`, which the
    /// audit reports as smaller than 44 pt. It is system chrome the app cannot size, so
    /// only that issue is accepted alongside `isSystemSearchPlaceholderContrast(_:)`.
    ///
    /// - Parameter issue: Issue reported by `performAccessibilityAudit`.
    /// - Returns: True to ignore the issue.
    @MainActor
    static func isSystemSearchIssue(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        if isSystemSearchPlaceholderContrast(issue) { return true }
        return issue.auditType == .hitRegion
            && (issue.detailedDescription + issue.compactDescription).contains("_UITextFieldClearButton")
    }

    /// Run an accessibility audit, again when it does not complete in time: the CI runner's
    /// virtual machine (or a loaded shared Mac) sometimes exceeds XCTest's audit deadline,
    /// reported either as `com.apple.xcode.xctest.accessibilityAudit` -56 (#388, the Songs
    /// scroll-away list) or as an `XCTFuture` 1000 "Timed out while running accessibility
    /// audit" (#429, the first-run guide over Songs at AX5).
    ///
    /// The first timeout retries the same audit once. A second timeout (the Song Row Visual
    /// Order list at AX5 missed the deadline twice in a row, #686) settles the runner and runs
    /// the same types again as smaller audits, one per type (``auditPasses(_:)``), so each
    /// fits the deadline; together they check exactly what the single audit checks. What the
    /// handler collected is cleared before each new attempt.
    ///
    /// - Parameters:
    ///   - app: The app to audit.
    ///   - types: The audit types.
    ///   - name: Names the retry activity.
    ///   - reset: Clears what the handler collected before a retry.
    ///   - handler: The issue handler.
    /// - Throws: A timeout of the last attempt or any other audit error.
    @MainActor
    static func performAuditRetryingTimeout(
        _ app: XCUIApplication,
        _ types: XCUIAccessibilityAuditType,
        name: String,
        reset: () -> Void,
        _ handler: @escaping (XCUIAccessibilityAuditIssue) throws -> Bool
    ) throws {
        do {
            try app.performAccessibilityAudit(for: types, handler)
            return
        } catch let error as NSError where isAuditTimeout(error) {
            XCTContext.runActivity(named: "Audit \(name) did not complete in time; retrying once") { _ in }
        }
        reset()
        do {
            try app.performAccessibilityAudit(for: types, handler)
            return
        } catch let error as NSError where isAuditTimeout(error) {
            XCTContext.runActivity(named: "Audit \(name) timed out again; running one audit per type") { _ in }
        }
        reset()
        RunLoop.current.run(until: Date().addingTimeInterval(FestivalApp.budget(1)))
        for pass in auditPasses(types) {
            try app.performAccessibilityAudit(for: pass, handler)
        }
    }

    /// Every audit type XCTest defines on iOS, in its header's order.
    static let knownAuditTypes: [XCUIAccessibilityAuditType] = [
        .contrast, .elementDetection, .hitRegion, .sufficientElementDescription,
        .dynamicType, .textClipped, .trait,
    ]

    /// The smaller audits that together check what one audit of `types` checks: one per
    /// known type, or `types` whole when it has bits XCTest does not name (such as `.all`,
    /// whose spare bits are not audits on their own).
    ///
    /// - Parameter types: The audit types.
    /// - Returns: The audits to run, in a stable order.
    static func auditPasses(_ types: XCUIAccessibilityAuditType) -> [XCUIAccessibilityAuditType] {
        let known = knownAuditTypes.reduce(into: XCUIAccessibilityAuditType()) { $0.formUnion($1) }
        guard known.isSuperset(of: types) else { return [types] }
        return knownAuditTypes.filter { types.contains($0) }
    }

    /// True for the errors XCTest reports when an audit misses its deadline.
    ///
    /// - Parameter error: The error `performAccessibilityAudit` threw.
    /// - Returns: True for a deadline, false for any real audit failure.
    static func isAuditTimeout(_ error: NSError) -> Bool {
        (error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56)
            || (error.domain == "com.apple.dt.XCTest.XCTFuture" && error.code == 1000)
    }

    /// The Songs list's pinned `.searchable` field, ready to type into.
    ///
    /// It is matched by its prompt "Filter Songs", so it is never confused with global
    /// search's field (`.agents/controls/global-search/ios.md`).
    ///
    /// - Parameter app: Foreground app on the Songs root.
    /// - Returns: The Songs search field.
    @MainActor
    static func songsSearchField(in app: XCUIApplication) -> XCUIElement {
        let field = app.searchFields.matching(
            NSPredicate(format: "placeholderValue == %@", "Filter Songs")
        ).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        return field
    }

    /// The top of the root tab bar, or the window's bottom where the shell shows none.
    ///
    /// The iPad flyout shell hides the root tab bar (`rootTabBarVisibility()`), so a
    /// regular-width iPad has no `TabBar` element and reading its frame fails the test.
    ///
    /// - Parameter app: Foreground app.
    /// - Returns: The y where bottom content stops.
    @MainActor
    static func tabBarTop(in app: XCUIApplication) -> CGFloat {
        let tabs = app.tabBars.firstMatch
        return tabs.exists ? tabs.frame.minY : app.windows.firstMatch.frame.maxY
    }

    /// The Songs search entry point: the pinned "Filter Songs" field.
    ///
    /// - Parameter app: Foreground app on the Songs root.
    /// - Returns: The visible search control.
    @MainActor
    static func songsSearchEntry(in app: XCUIApplication) -> XCUIElement {
        app.searchFields["Filter Songs"]
    }

    /// Scroll a large-type error until Retry is both tappable and above native navigation.
    ///
    /// - Parameter app: Foreground error scenario on a phone or tablet simulator.
    /// - Throws: Retry remains outside the usable viewport after eight deliberate swipes.
    @MainActor
    static func revealFailureAction(_ app: XCUIApplication) throws {
        let retry = app.buttons["Retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        let tabs = app.tabBars.firstMatch
        let errorScroll = app.scrollViews.containing(.button, identifier: "Retry").firstMatch
        for _ in 0..<8 {
            let limit = tabs.exists
                ? tabs.frame.minY : app.windows.firstMatch.frame.maxY - 16
            if retry.isHittable && retry.frame.maxY <= limit { break }
            if errorScroll.exists && errorScroll.isHittable {
                errorScroll.swipeUp()
            } else {
                app.swipeUp()
            }
        }
        let limit = tabs.exists
            ? tabs.frame.minY : app.windows.firstMatch.frame.maxY - 16
        XCTAssertTrue(
            retry.isHittable,
            "Retry \(retry.frame) is not reachable; window \(app.windows.firstMatch.frame), "
                + "scroll \(errorScroll.exists ? errorScroll.frame : .zero), "
                + "tabs \(tabs.exists ? tabs.frame : .zero)"
        )
        XCTAssertLessThanOrEqual(
            retry.frame.maxY, limit,
            "Retry falls under native navigation at accessibility text size"
        )
    }

    /// Require a real gold FC outline or graded green fill in rendered score pixels.
    ///
    /// - Parameters:
    ///   - element: Fully visible, separately accessible native accuracy pill.
    ///   - fullCombo: Whether the validated score explicitly reports a full combo.
    /// - Throws: An absent or visually incorrect accent on the named badge.
    @MainActor
    static func assertScoreAccuracyAccent(
        _ element: XCUIElement, fullCombo: Bool
    ) throws {
        XCTAssertTrue(element.isHittable)
        let image = try XCTUnwrap(element.screenshot().image.cgImage)
        let pixels = try bitmapPixels(image)
        var gold = 0
        var graded = 0
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let red = Int(pixels[offset])
            let green = Int(pixels[offset + 1])
            let blue = Int(pixels[offset + 2])
            if red >= 220 && green >= 170 && blue <= 65 {
                gold += 1
            }
            if green >= 50 && green >= red + 25 && green >= blue + 5 {
                graded += 1
            }
        }
        if fullCombo {
            XCTAssertGreaterThan(gold, 40, "FC outline is not visibly gold")
            XCTAssertEqual(graded, 0, "FC badge shows a graded non-FC fill")
        } else {
            XCTAssertEqual(gold, 0, "Non-FC accuracy is misleadingly gold")
            XCTAssertGreaterThan(graded, 80, "Non-FC accuracy lacks graded fill")
        }
        let inset = max(8, min(image.width, image.height) / 12)
        let content = try XCTUnwrap(image.cropping(to: CGRect(
            x: inset, y: inset,
            width: image.width - inset * 2,
            height: image.height - inset * 2
        )))
        let contrast = try measuredTextContrast(in: bitmapPixels(content))
        XCTAssertGreaterThan(
            contrast.brightPixels, 80,
            "\(element.label) has no visible accuracy text"
        )
        XCTAssertGreaterThanOrEqual(
            contrast.ratio, 4.5,
            "\(element.label) text contrast \(contrast.ratio):1 is below 4.5:1"
        )
    }

    /// Keep equal-digit scores in one column despite the visible FC prefix.
    ///
    /// - Parameters:
    ///   - firstScore: Fully visible non-FC numeric score.
    ///   - secondScore: Equal-width full-combo numeric score.
    ///   - firstBadge: Graded non-FC accuracy pill.
    ///   - secondBadge: Gold full-combo accuracy pill.
    @MainActor
    static func assertAlignedScoreColumn(
        firstScore: XCUIElement, secondScore: XCUIElement,
        firstBadge: XCUIElement, secondBadge: XCUIElement
    ) {
        XCTAssertTrue(firstScore.isHittable && secondScore.isHittable)
        assertAlignedScoreEnds(firstScore, secondScore)
        XCTAssertLessThanOrEqual(
            abs(firstBadge.frame.minX - secondBadge.frame.minX), 1,
            "FC and non-FC badges must occupy the same column"
        )
    }

    /// Keep equal-width numeric scores aligned even when accuracy is absent.
    ///
    /// - Parameters:
    ///   - first: Source-proven score on the first visible chart row.
    ///   - second: Score of the same digit length with or without a badge.
    @MainActor
    static func assertAlignedScoreEnds(_ first: XCUIElement, _ second: XCUIElement) {
        XCTAssertTrue(first.exists && second.exists)
        XCTAssertLessThanOrEqual(
            abs(first.frame.maxX - second.frame.maxX), 1,
            "An FC or missing accuracy must not shift the numeric score column"
        )
    }

    /// Check actual rendered text contrast against its median surface.
    ///
    /// - Parameters:
    ///   - element: A completely visible text action or header.
    ///   - app: Foreground app providing the composited screenshot.
    ///   - leadingTextWidth: For wide rows, limit the crop to its leading text.
    ///   - horizontalOrigin: A visible detail-pane anchor when iPadOS reports full-window bounds.
    ///   - hitTarget: The enclosing button when the text isn't a separate accessibility action.
    ///   - isStaticHeading: Check visible geometry and paint rather than a tap point for a passive heading.
    /// - Throws: A missing screenshot or insufficient 4.5:1 rendered contrast.
    @MainActor
    static func assertHeaderContrast(
        _ element: XCUIElement, in app: XCUIApplication,
        leadingTextWidth: CGFloat? = nil, horizontalOrigin: CGFloat? = nil,
        hitTarget: XCUIElement? = nil, isStaticHeading: Bool = false
    ) throws {
        XCTAssertTrue(element.exists)
        if hitTarget != nil || !isStaticHeading {
            XCTAssertTrue((hitTarget ?? element).isHittable)
        }
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let window = app.windows.firstMatch.frame
        let frame = element.frame
        if isStaticHeading {
            XCTAssertEqual(element.elementType, .staticText)
            XCTAssertTrue(frame.height > 0 && frame.minY >= window.minY && frame.maxY <= window.maxY,
                          "Heading is outside the visible window")
        }
        if let hitTarget {
            XCTAssertTrue(window.contains(frame) && hitTarget.frame.contains(frame), "Text is outside its visible button")
        }
        let scaleX = Double(image.width) / window.width
        let scaleY = Double(image.height) / window.height
        let width = min(frame.width, leadingTextWidth ?? frame.width)
        if let horizontalOrigin {
            XCTAssertGreaterThanOrEqual(horizontalOrigin, window.minX)
            XCTAssertLessThanOrEqual(horizontalOrigin + width, window.maxX)
        }
        let cropRect = CGRect(
            x: ((horizontalOrigin ?? frame.minX) - window.minX) * scaleX,
            y: (frame.minY - window.minY) * scaleY,
            width: width * scaleX,
            height: frame.height * scaleY
        ).integral
        let crop = try XCTUnwrap(image.cropping(to: cropRect))
        let measured = try measuredTextContrast(in: bitmapPixels(crop))
        XCTAssertGreaterThan(
            measured.brightPixels, 100,
            "\(element.label) has no readable text pixels in its rendered section"
        )
        XCTAssertGreaterThanOrEqual(
            measured.ratio, 4.5,
            "\(element.label) lacks readable rendered contrast "
                + "(background \(measured.background), text \(measured.text), "
                + "element \(frame), window \(window), crop \(cropRect))"
        )
    }

    /// Measure actual text and background luminance from one composited crop.
    ///
    /// - Parameter bytes: Opaque RGBA screenshot pixels of the intended text surface.
    /// - Returns: Contrast ratio, median surface, bright glyphs and their count.
    /// - Throws: A screenshot without any readable pixels.
    @MainActor
    static func measuredTextContrast(
        in bytes: [UInt8]
    ) throws -> (ratio: Double, background: Double, text: Double, brightPixels: Int) {
        let luminances = stride(from: 0, to: bytes.count, by: 4).map { offset in
            (0..<3).map { channel -> Double in
                let value = Double(bytes[offset + channel]) / 255
                return value <= 0.04045
                    ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
        }.map { channels in
            0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
        }.sorted()
        _ = try XCTUnwrap(luminances.first)
        let background = luminances[luminances.count / 2]
        let text = luminances[luminances.count * 99 / 100]
        return (
            (text + 0.05) / (background + 0.05),
            background, text,
            luminances.filter { $0 > background * 3 }.count
        )
    }

    /// Decode one native screenshot into opaque RGBA bytes for visual assertions.
    ///
    /// - Parameter image: Screenshot or cropped screenshot on the current simulator.
    /// - Returns: Row-major red, green, blue and alpha bytes.
    /// - Throws: Unavailable bitmap context.
    @MainActor
    static func bitmapPixels(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(
                x: 0, y: 0, width: image.width, height: image.height
            ))
        }
        return bytes
    }

    /// Measure real rendered text height instead of assuming a SwiftUI font modifier scales.
    ///
    /// - Parameter element: A visible opaque Form button with bright text.
    /// - Returns: Vertical extent of its near-white glyph pixels.
    /// - Throws: A missing element screenshot or inaccessible text pixels.
    @MainActor
    static func brightGlyphHeight(in element: XCUIElement) throws -> Int {
        let image = try XCTUnwrap(element.screenshot().image.cgImage)
        let pixels = try bitmapPixels(image)
        var first: Int?
        var last: Int?
        for y in 0..<image.height {
            for x in 0..<image.width {
                let offset = (y * image.width + x) * 4
                if pixels[offset] > 200 && pixels[offset + 1] > 200
                    && pixels[offset + 2] > 200 {
                    if first == nil { first = y }
                    last = y
                    break
                }
            }
        }
        let initial = try XCTUnwrap(first)
        let final = try XCTUnwrap(last)
        return final - initial + 1
    }

    /// Measures the painted height of a near-white symbol in one composited control.
    ///
    /// - Parameters:
    ///   - screenshot: The app capture containing the symbol.
    ///   - window: The app's window frame.
    ///   - control: The enclosing control's screen frame.
    ///   - centerX: The symbol center in screen points.
    /// - Returns: The foreground symbol's vertical painted bounds.
    /// - Throws: A missing symbol or inaccessible screenshot pixels.
    @MainActor
    static func brightSymbolHeight(
        in screenshot: XCUIScreenshot,
        window: CGRect,
        control: CGRect,
        centerX: CGFloat
    ) throws -> CGFloat {
        let image = try uprightDuoBitmap(screenshot, window: window)
        let pixels = try bitmapPixels(image)
        let scaleX = CGFloat(image.width) / window.width
        let scaleY = CGFloat(image.height) / window.height
        let halfWidth: CGFloat = 14
        let halfHeight = min(32, control.height * 0.35)
        let sample = CGRect(
            x: max(control.minX, centerX - halfWidth),
            y: control.midY - halfHeight,
            width: min(control.maxX, centerX + halfWidth)
                - max(control.minX, centerX - halfWidth),
            height: halfHeight * 2
        )
        let minX = max(0, Int(((sample.minX - window.minX) * scaleX).rounded(.up)))
        let maxX = min(image.width - 1, Int(((sample.maxX - window.minX) * scaleX).rounded(.down)))
        let minY = max(0, Int(((sample.minY - window.minY) * scaleY).rounded(.up)))
        let maxY = min(image.height - 1, Int(((sample.maxY - window.minY) * scaleY).rounded(.down)))
        XCTAssertLessThan(minX, maxX, "Symbol sample lies outside the screenshot: \(sample)")
        XCTAssertLessThan(minY, maxY, "Symbol sample lies outside the screenshot: \(sample)")

        var first: Int?
        var last: Int?
        for y in minY...maxY {
            var painted = 0
            for x in minX...maxX {
                let offset = (y * image.width + x) * 4
                let red = Int(pixels[offset])
                let green = Int(pixels[offset + 1])
                let blue = Int(pixels[offset + 2])
                if min(red, green, blue) >= 100 && max(red, green, blue) - min(red, green, blue) <= 70 {
                    painted += 1
                }
            }
            guard painted >= 3 else { continue }
            if first == nil { first = y }
            last = y
        }
        let initial = try XCTUnwrap(first, "No near-white glyph pixels in \(sample)")
        let final = try XCTUnwrap(last, "No near-white glyph pixels in \(sample)")
        return CGFloat(final - initial + 1) / scaleY
    }

    /// Sample an interior 16-by-16 grid from one screenshot, avoiding native chrome.
    ///
    /// - Parameter app: Visible native Songs destination.
    /// - Returns: 768 sRGB bytes from visible background behind the song list.
    /// - Throws: Missing screenshot backing pixels.
    @MainActor
    static func backgroundSignature(_ app: XCUIApplication) throws -> [UInt8] {
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let left = image.width * 56 / 100
        let top = image.height * 52 / 100
        let width = image.width * 95 / 100 - left
        let height = image.height * 83 / 100 - top
        let crop = try XCTUnwrap(image.cropping(to: CGRect(
            x: left, y: top, width: width, height: height
        )))
        let bytes = try bitmapPixels(crop)
        var signature: [UInt8] = []
        for row in 0..<16 {
            for column in 0..<16 {
                let x = (column * crop.width + crop.width / 2) / 16
                let y = (row * crop.height + crop.height / 2) / 16
                let index = (y * crop.width + x) * 4
                signature.append(contentsOf: bytes[index..<(index + 3)])
            }
        }
        return signature
    }

    /// Only an explicitly signaled local fixture may move publication seven to eight.
    struct FixturePublicationAdvance: Decodable {
        let publicationId: Int
    }

    /// Numeric-only diagnostic for a dedicated, locally owned rollover fixture.
    struct FixturePublicationJoinReads: Decodable {
        let shop: Int?
        let player: Int?
        let failedSongs: Int?
    }

    /// Advance only an exact fixture port after the native before-state is visible.
    ///
    /// - Parameters:
    ///   - port: Runner-owned command-rollover listener on loopback.
    ///   - unchanged: Keep the Songs response identical across the publication.
    /// - Throws: Missing local endpoint, invalid publication or non-200 result.
    @MainActor
    static func advanceFixturePublication(
        port: Int, unchanged: Bool = false
    ) async throws {
        let query = unchanged ? "?unchanged=1" : ""
        let url = try XCTUnwrap(
            URL(string: "http://127.0.0.1:\(port)/__fixture__/advance-publication\(query)")
        )
        let (data, response) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(
            try JSONDecoder().decode(FixturePublicationAdvance.self, from: data).publicationId, 8
        )
    }

    /// Read sanitized request generations without inspecting profile or Shop content.
    ///
    /// - Parameter port: Dedicated pinned Join fixture for this simulator family.
    /// - Returns: New Shop/player successes and an explicit new Songs failure.
    /// - Throws: Invalid JSON, nonlocal endpoint or unexpected HTTP response.
    @MainActor
    static func fixturePublicationJoinReads(
        port: Int
    ) async throws -> FixturePublicationJoinReads {
        let url = try XCTUnwrap(
            URL(string: "http://127.0.0.1:\(port)/__fixture__/publication-join-reads")
        )
        let (data, response) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return try JSONDecoder().decode(FixturePublicationJoinReads.self, from: data)
    }

    /// Require visible neutral-white fixture pixels after native 0.7 dimming.
    ///
    /// - Parameter app: Foreground page with one fixture-white artwork path.
    /// - Throws: A screenshot without at least 32 uncovered white-art grid cells.
    @MainActor
    static func assertWhiteArtVisible(in app: XCUIApplication) async throws {
        var uncoveredCells = 0
        for _ in 0..<25 {
            let colors = try backgroundSignature(app)
            uncoveredCells = stride(from: 0, to: colors.count, by: 3).filter { offset in
                let red = Int(colors[offset])
                let green = Int(colors[offset + 1])
                let blue = Int(colors[offset + 2])
                return (55...95).contains(red) && abs(red - green) <= 10
                    && abs(red - blue) <= 10
            }.count
            if uncoveredCells > 32 { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertGreaterThan(
            uncoveredCells, 32,
            "Accessibility audit did not display a dimmed pure-white original cover"
        )
    }

    /// Compare equally sized sRGB signatures without including the device clock.
    ///
    /// - Parameters:
    ///   - first: Initial pixel.
    ///   - second: Later pixel.
    /// - Returns: Total channel distance between the two colors.
    static func pixelDistance(_ first: [UInt8], _ second: [UInt8]) -> Int {
        zip(first, second).reduce(0) { total, channels in
            total + abs(Int(channels.0) - Int(channels.1))
        }
    }

    /// Wait for an approved one-shot fixture to stop listening before offline actions.
    ///
    /// - Parameter port: Loopback one-shot fixture (8771-8775).
    /// - Throws: Unexpected transport failure or listener that never closes.
    @MainActor
    static func awaitClosedFixture(port: Int) async throws {
        let health = try XCTUnwrap(
            URL(string: "http://127.0.0.1:\(port)/__fixture__/health")
        )
        var disconnected = false
        for _ in 0..<40 {
            do {
                _ = try await URLSession.shared.data(
                    for: URLRequest(url: health, timeoutInterval: 1)
                )
            } catch let error as URLError where error.code == .cannotConnectToHost {
                disconnected = true
                break
            } catch let error as URLError where
                error.code == .networkConnectionLost || error.code == .timedOut {
                try await Task.sleep(for: .milliseconds(100))
                continue
            } catch {
                XCTFail("Unexpected local fixture failure: \(error.localizedDescription)")
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(disconnected, "One-shot headerless fixture did not close its listener")
    }

    struct FixtureScoreQuery: Decodable {
        let last: Request?

        struct Request: Decodable {
            let top: Int
            let offset: Int
            let leeway: Double?
        }
    }

    /// Inspect only loopback fixture query numbers, never a service account.
    ///
    /// - Parameter fullOnly: Exclude ten-row Detail previews when auditing the full chart.
    /// - Returns: The most recent validated synthetic query in the selected channel.
    /// - Throws: A missing fixture listener or invalid diagnostic response.
    @MainActor
    static func latestFixtureScoreQuery(
        fullOnly: Bool = false
    ) async throws -> FixtureScoreQuery.Request {
        let name = fullOnly ? "last-full-score-query" : "last-score-query"
        let url = URL(string: "http://127.0.0.1:8765/__fixture__/\(name)")!
        let (data, response) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return try XCTUnwrap(JSONDecoder().decode(FixtureScoreQuery.self, from: data).last)
    }

    /// Scroll the lazily created native Settings Form to a visible control.
    ///
    /// - Parameters:
    ///   - element: Settings action to reveal before tapping or asserting.
    ///   - app: Fixture app with the Settings Form visible.
    ///   - scrollingUp: Preferred direction, reversed if Settings retained its scroll position.
    @MainActor
    static func reveal(_ element: XCUIElement, in app: XCUIApplication, scrollingUp: Bool) {
        let window = app.windows.firstMatch
        for direction in [scrollingUp, !scrollingUp] {
            for _ in 0..<8 {
                if element.isHittable {
                    if clearsBottomChrome(element, in: app) { return }
                    let beforeY = element.frame.minY
                    // Hittable but under bottom chrome: XCUITest reports it hittable
                    // while a tap can hit the tab bar or a floating page tool instead.
                    window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                        .press(
                            forDuration: 0.05,
                            thenDragTo: window.coordinate(
                                withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)
                            )
                        )
                    if element.isHittable, abs(element.frame.minY - beforeY) < 1 {
                        return
                    }
                    continue
                }
                if window.frame.height < 500 {
                    let fromY: CGFloat = direction ? 0.72 : 0.28
                    let toY: CGFloat = direction ? 0.28 : 0.72
                    window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: fromY))
                        .press(
                            forDuration: 0.05,
                            thenDragTo: window.coordinate(
                                withNormalizedOffset: CGVector(dx: 0.5, dy: toY)
                            )
                        )
                } else if direction {
                    app.swipeUp()
                } else {
                    app.swipeDown()
                }
            }
        }
        XCTAssertTrue(
            element.isHittable,
            "Settings control not reachable: \(element.identifier); visible controls: "
                + "\(app.buttons.allElementsBoundByIndex.prefix(16).map(\.label))"
        )
    }

    /// Whether a control sits wholly above the floating page tools and the tab bar.
    ///
    /// The iPhone's floating page-tool row (`fst.page-tools`, e.g. Settings' Quick Links
    /// button) sits above the tab bar at the trailing edge, over the end of a low switch
    /// row's track: a tap there opened Quick Links instead of flipping the switch (#687).
    ///
    /// - Parameters:
    ///   - element: Hittable control to check.
    ///   - app: Foreground app.
    /// - Returns: `true` when nothing at the bottom of the window can take its taps.
    @MainActor
    static func clearsBottomChrome(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        let window = app.windows.firstMatch.frame
        var limit = window.maxY
        let tools = app.descendants(matching: .any).matching(identifier: "fst.page-tools").firstMatch
        if tools.exists, !tools.frame.isEmpty, tools.frame.minY > window.midY {
            limit = min(limit, tools.frame.minY)
        }
        // iPad's tab bar sits at the top of the window, above the content.
        let tabs = app.tabBars.firstMatch
        if tabs.exists, tabs.frame.minY > window.midY { limit = min(limit, tabs.frame.minY) }
        return element.frame.maxY <= limit
    }

    /// Width of the iOS 26/27 system switch's track (63 x 28 pt).
    static let switchTrackWidth: CGFloat = 63

    /// From the end of the switch's track the thumb is not at to the middle of the track
    /// the thumb leaves bare: the thumb covers about 2–39 pt of the 63 pt track, so the
    /// bare part is the other 22 pt (#659).
    static let switchBareTrackInset: CGFloat = 12

    /// Where one tap flips a SwiftUI `Toggle` row's system switch: the part of its track the
    /// thumb leaves bare, read from the switch's value when this is called (off: the
    /// trailing end; on: the leading end).
    ///
    /// Never tap the thumb (#626, #636, #659): on iOS 26 and later the thumb takes a touch as
    /// the start of a drag, and on the slow CI runner a synthesized tap held there (the
    /// event took about 2 s) neither moved nor flipped it. The track's centre, 31.5 pt in,
    /// is under the thumb in both states; the thumb's rim, where `dx: 0.9` of a 338 pt row
    /// lands, missed too. The row's inner system switch is tapped
    /// `switchBareTrackInset` from its bare end; without one, the switch is taken to end
    /// at the row's trailing edge.
    ///
    /// - Parameter element: The toggle's switch element (row or bare switch).
    /// - Returns: The coordinate to tap once.
    @MainActor
    static func switchBareTrack(of element: XCUIElement) -> XCUICoordinate {
        let isOn = element.value as? String == "1"
        let inner = element.switches.firstMatch
        let row = element.frame
        let point = bareTrackPoint(row: row, inner: inner.exists ? inner.frame : nil, isOn: isOn)
        return element.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x - row.minX, dy: point.y - row.minY))
    }

    /// The screen point ``switchBareTrack(of:)`` taps, from frames already read.
    ///
    /// - Parameters:
    ///   - row: The toggle's switch element's frame (row or bare switch).
    ///   - inner: The row's inner system switch's frame, or nil when it has none.
    ///   - isOn: Whether the switch is on now.
    /// - Returns: `switchBareTrackInset` in from the bare end of the inner switch's track,
    ///   at its vertical middle; without a distinct inner switch, the same point of a
    ///   `switchTrackWidth` track ending at the row's trailing edge (never left of the
    ///   row's middle).
    static func bareTrackPoint(row: CGRect, inner: CGRect?, isOn: Bool) -> CGPoint {
        if let inner, !inner.isEmpty, inner != row {
            let inset = min(switchBareTrackInset, inner.width / 2)
            return CGPoint(x: isOn ? inner.minX + inset : inner.maxX - inset, y: inner.midY)
        }
        let width = max(row.width, 1)
        let fromTrailing = isOn ? switchTrackWidth - switchBareTrackInset : switchBareTrackInset
        return CGPoint(x: row.minX + width * max(0.5, (width - fromTrailing) / width), y: row.midY)
    }

    /// How long one switch tap holds its touch down: about a person's tap.
    ///
    /// XCTest's own `tap()` lifts after about 45 ms. The system switch flips from a long-press
    /// recognizer with a 10 ms minimum, so that recognizer's timer must fire while the finger
    /// is still down. On a fresh CI simulator the main thread was busy for 42 ms right after
    /// touch-down, the timer only ran after the lift, and the recognizer failed: the switch
    /// never flipped (#665). A 0.2 s hold outlasts that work; it is still far below the
    /// 0.5 s a context menu needs.
    static let switchTapHold: TimeInterval = 0.2

    /// Tap a SwiftUI `Toggle` row's system switch once, on the part of its track the thumb
    /// leaves bare (`switchBareTrack(of:)`), holding for `switchTapHold`.
    ///
    /// - Parameter element: The toggle's switch element (row or bare switch).
    @MainActor
    static func tapSwitch(_ element: XCUIElement) {
        switchBareTrack(of: element).press(forDuration: switchTapHold)
    }

    /// Wait until a control's frame stops moving (a reveal's fling has come to rest), so a
    /// coordinate tap is not taken by the scroll view to stop the scroll.
    ///
    /// - Parameter element: The control about to be tapped.
    @MainActor
    static func waitUntilFrameSettles(_ element: XCUIElement) {
        var last = element.frame
        let deadline = Date().addingTimeInterval(FestivalApp.budget(3))
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(FestivalApp.budget(0.25)))
            let frame = element.frame
            if frame == last { return }
            last = frame
        }
    }

    /// Toggle the trailing native switch only when its current value differs, with one tap
    /// on its bare track that must flip it exactly once.
    ///
    /// - Parameters:
    ///   - element: Settings switch, not the surrounding static-text label.
    ///   - value: Expected accessibility value, `0` or `1`.
    @MainActor
    static func setSwitch(_ element: XCUIElement, to value: String) {
        if element.value as? String != value {
            waitUntilFrameSettles(element)
            tapSwitch(element)
            let changed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", value), object: element
            )
            XCTAssertEqual(
                XCTWaiter.wait(for: [changed], timeout: FestivalApp.budget(3)), .completed,
                "Settings switch \(element.identifier) did not settle after one tap; "
                    + "current value \(element.value as? String ?? "unavailable"), frame \(element.frame)"
            )
            // Exactly once: a late second flip (a row tap doubling the switch's) fails too.
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertEqual(
            element.value as? String, value,
            "Settings control \(element.identifier), frame \(element.frame), "
                + "hittable \(element.isHittable)"
        )
    }

    /// ``setSwitch(_:to:)`` read from retried app snapshots and pressed at a point rooted
    /// at the app, for a switch a journey reaches late on a starved runner.
    ///
    /// The live version re-resolves the switch for every `value` and `frame` read and while
    /// XCTest synthesizes the press; on the folded iPhone Duo after a long sheet audit one of
    /// those evaluations hung past XCTest's retries ("Find the '1' Switch", "Timed out while
    /// evaluating UI query") and failed the test (#694). A snapshot that throws is retried
    /// (``FestivalApp/snapshot(of:within:until:)``). The rules are unchanged: one press on
    /// the bare track (``bareTrackPoint(row:inner:isOn:)``) after the row stops moving,
    /// held for ``switchTapHold``, must reach `value`, and the value must still be `value`
    /// 0.5 s later.
    ///
    /// - Parameters:
    ///   - identifier: The toggle's switch identifier (row or bare switch), revealed first.
    ///   - value: Expected accessibility value, `0` or `1`.
    ///   - app: The running app.
    /// - Throws: A snapshot XCTest could not take after its retries.
    @MainActor
    static func setSwitch(_ identifier: String, to value: String, in app: XCUIApplication) throws {
        func read(until ready: (XCUIElementSnapshot) -> Bool = { _ in true }) throws -> XCUIElementSnapshot? {
            let root = try FestivalApp.snapshot(of: app, within: FestivalApp.budget(3)) { root in
                FestivalApp.node(identifier, in: root).map(ready) ?? false
            }
            return FestivalApp.node(identifier, in: root)
        }
        guard var row = try read() else {
            XCTFail("Switch \(identifier) not found")
            return
        }
        if row.value as? String != value {
            let settle = Date().addingTimeInterval(FestivalApp.budget(3))
            while Date() < settle {
                RunLoop.current.run(until: Date().addingTimeInterval(FestivalApp.budget(0.25)))
                guard let next = try read() else { break }
                let still = next.frame == row.frame
                row = next
                if still { break }
            }
            let inner = FestivalApp.nodes(in: row) { $0.elementType == .switch && $0 !== row }.first
            let point = bareTrackPoint(row: row.frame, inner: inner?.frame, isOn: row.value as? String == "1")
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: point.x, dy: point.y))
                .press(forDuration: switchTapHold)
            let changed = try read { $0.value as? String == value }
            XCTAssertEqual(
                changed?.value as? String, value,
                "Switch \(identifier) did not settle after one tap at \(point); frame \(row.frame)"
            )
            // Exactly once: a late second flip (a row tap doubling the switch's) fails too.
            Thread.sleep(forTimeInterval: 0.5)
        }
        let final = try read()
        XCTAssertEqual(final?.value as? String, value, "Switch \(identifier), frame \(String(describing: final?.frame))")
    }

    /// Attach only the app's current display to the Xcode result bundle.
    ///
    /// - Parameters:
    ///   - app: Launched Festival fixture app.
    ///   - name: Named page/state/orientation for the evidence matrix.
    @MainActor
    static func record(_ app: XCUIApplication, name: String) {
        XCTContext.runActivity(named: name) { activity in
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = name
            screenshot.lifetime = .keepAlways
            activity.add(screenshot)
        }
    }
}
