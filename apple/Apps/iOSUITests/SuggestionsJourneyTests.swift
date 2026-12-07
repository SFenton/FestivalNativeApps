import UIKit
import XCTest

/// Fixture-backed native journeys for the Suggestions tab: the no-profile guard, the
/// generated-list-or-empty transition once a player is selected, the Filter sheet's
/// live filter (Close/Reset) and incremental loading when enough categories
/// exist.
///
/// The shared loopback fixture (`tools/mock_service.py`, default scenario) only serves two
/// synthetic songs, so `SuggestionGenerator` may legitimately produce zero categories for a
/// fixture player (most pipelines need three or more eligible songs). These journeys assert
/// the real reachable outcome — `fst.suggestions.list` or `fst.suggestions.no-results`, never
/// a stuck `fst.suggestions.loading` — rather than assuming a populated mix. See
/// `.agents/pages/suggestions/ios.md` and PROGRESS.md's Suggestions follow-up note for a
/// richer `--large-catalogue` fixture used to exercise incremental loading and Start New Mix.
final class SuggestionsJourneyTests: XCTestCase {
    /// Launch without a previously selected app profile.
    ///
    /// - Returns: Native app launcher that clears only the Debug selected-identity key.
    @MainActor
    private func fixtureApp() -> XCUIApplication {
        FestivalApp.makeApp([
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_DEBUG_TAB": "suggestions",
        ])
    }

    /// Wait for the screen to leave its transient loading spinner.
    ///
    /// - Parameter app: Foreground Suggestions destination after a profile is selected.
    /// - Returns: Whichever terminal state actually appeared.
    @MainActor
    @discardableResult
    private func awaitSuggestionsSettled(in app: XCUIApplication) -> XCUIElement {
        let list = app.descendants(matching: .any).matching(identifier: "fst.suggestions.list").firstMatch
        let empty = app.descendants(matching: .any)
            .matching(identifier: "fst.suggestions.no-results").firstMatch
        let settled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true"), object: list
        )
        let settledEmpty = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true"), object: empty
        )
        let result = XCTWaiter.wait(for: [settled], timeout: 1)
        if result == .completed { return list }
        _ = XCTWaiter.wait(for: [settledEmpty], timeout: 20)
        return list.exists ? list : empty
    }

    /// Anonymous, Suggestions is not offered at all (profile-only routes are hidden and
    /// redirect to Songs, web parity); selecting a player adds the tab, which settles
    /// into a list (or an honest empty mix) instead of a stuck spinner.
    ///
    /// - Throws: A Suggestions tab while anonymous, or a stuck loading spinner.
    @MainActor
    func testSuggestionsRequiresProfileThenSettlesAfterSelection() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        let suggestionsTab = SongsUITestSupport.rootControl("Suggestions", app: app)
        XCTAssertTrue(app.buttons["fst.shell.profile"].waitForExistence(timeout: 15))
        XCTAssertFalse(suggestionsTab.exists, "Suggestions must be hidden without a selected player")
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(identifier: "fst.suggestions.list").firstMatch.exists)
        record(app, name: "suggestions-hidden-anonymous")

        SongsUITestSupport.viewFixturePlayer("fixture-player-1", query: "Fixture Player 1", in: app)
        SongsUITestSupport.selectViewedPlayer(in: app)
        XCTAssertTrue(suggestionsTab.waitForExistence(timeout: 10))
        suggestionsTab.tap()

        let settled = awaitSuggestionsSettled(in: app)
        XCTAssertTrue(
            settled.exists,
            "Suggestions never left loading: \(app.debugDescription.prefix(1_600))"
        )
        record(app, name: "suggestions-settled-after-selection")
        XCTAssertTrue(app.buttons["fst.suggestions.filter-button"].waitForExistence(timeout: 5))
    }

    /// Filter changes apply live (no Cancel/Apply), persist across reopening, and Reset
    /// restores defaults; Close is the sheet's only toolbar action.
    ///
    /// - Throws: A missing form control or a change that did not persist.
    @MainActor
    func testSuggestionsFilterAppliesLiveAndResets() throws {
        continueAfterFailure = false
        let app = launchFilterFixture()

        var form = openFilter(in: app)
        let done = app.buttons["fst.suggestions.filter.done"]
        XCTAssertFalse(app.buttons["fst.suggestions.filter.apply"].exists)
        XCTAssertFalse(app.buttons["fst.suggestions.filter.cancel"].exists)
        record(app, name: "suggestions-filter-default")

        let nearFC = app.switches["fst.suggestions.filter.type.nearFC"]
        reveal([nearFC], in: form)
        let before = try XCTUnwrap(nearFC.value as? String)
        nearFC.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value != %@", before), object: nearFC
        )
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
        let saved = try XCTUnwrap(nearFC.value as? String)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10))

        form = openFilter(in: app)
        reveal([nearFC], in: form)
        XCTAssertEqual(nearFC.value as? String, saved, "A live change did not persist")
        let reset = app.buttons["fst.suggestions.filter.reset"]
        reveal([reset], in: form)
        reset.tap()
        reveal([nearFC], in: form, scrollingUp: false)
        XCTAssertEqual(nearFC.value as? String, "1")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10))
        record(app, name: "suggestions-filter-reset")
    }

    /// A General row exposes one switch and paints its full title and caption at AX5.
    @MainActor
    func testSuggestionsGeneralSwitchIncludesCaptionAndScales() throws {
        continueAfterFailure = false
        let nearFCID = "fst.suggestions.filter.type.nearFC"
        let caption = "Songs you're close to full-comboing."
        var defaultHeight: CGFloat = 0
        for (size, name) in [("UICTContentSizeCategoryL", "default"),
                             ("UICTContentSizeCategoryAccessibilityXXXL", "ax5")] {
            let app = launchFilterFixture(category: size)
            defer { app.terminate() }
            let form = openFilter(in: app)
            let nearFC = app.switches[nearFCID]
            reveal([nearFC], in: form)
            XCTAssertEqual(nearFC.label, "Near FC, \(caption)")
            let standaloneCaptions = try FestivalApp.snapshotNodes(in: form) {
                $0.elementType == .staticText && $0.label == caption
            }
            let switchCaptions = try FestivalApp.snapshotNodes(in: nearFC) {
                $0.elementType == .staticText && $0.label == caption
            }
            XCTAssertEqual(standaloneCaptions.count, switchCaptions.count, "The caption is repeated outside the switch")
            XCTAssertGreaterThanOrEqual(nearFC.frame.width, 44)
            let height = nearFC.frame.height
            if name == "default" {
                defaultHeight = height
                XCTAssertGreaterThanOrEqual(height, 60, "Title and caption need the native vertical inset")
                let general = try FestivalApp.snapshotNodes(in: form) {
                    $0.elementType == .switch && $0.identifier.hasPrefix("fst.suggestions.filter.type.")
                }
                XCTAssertEqual(Array(general.prefix(2).map(\.identifier)), [
                    nearFCID, "fst.suggestions.filter.type.starProgress",
                ])
            } else {
                XCTAssertGreaterThan(height, defaultHeight * 1.35)
            }
            record(app, name: "suggestions-filter-general-\(name)")
            if name == "ax5" {
                let starProgress = app.switches["fst.suggestions.filter.type.starProgress"]
                reveal([starProgress], in: form)
                let viewport = form.frame.intersection(app.windows.firstMatch.frame)
                let top = viewport.minY + 60
                let bottom = viewport.maxY - 8
                let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.55))
                for _ in 0..<5 {
                    let frame = starProgress.frame
                    if frame.minY >= top && frame.maxY <= bottom { break }
                    let travel = viewport.height * 0.3
                    let shift = min(travel, max(-travel, (top + bottom) / 2 - frame.midY))
                    let end = start.withOffset(CGVector(dx: 0, dy: shift))
                    start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
                }
                record(app, name: "suggestions-filter-general-star-progress-ax5")
                XCTAssertLessThanOrEqual(starProgress.frame.maxY, bottom, "The whole switch row must be visible")
                XCTAssertGreaterThanOrEqual(starProgress.frame.minY, top, "The title must clear the top fade")
                let expected = ["Star Progress", "Push five-star runs to gold, or gain more stars."]
                let paint = RecognizedText.recognize(
                    starProgress, label: expected.joined(separator: " "), frame: starProgress.frame
                )
                for text in expected {
                    XCTAssertTrue(RecognizedText.showsWhole(text, in: paint.text), paint.text ?? "Missing switch text")
                }
            }
        }
    }

    /// Hiding an instrument updates the rows of an existing mixed-instrument card in place.
    @MainActor
    func testSuggestionsInstrumentFilterRefreshesExistingMixedCard() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-suggestions-dense:Dense Suggestions"
        app.launchEnvironment["FST_DEBUG_ROUTE"] = "suggestions"
        app.launchArguments += ["-fst.suggestions.filter", ""]
        app.launch()

        let list = awaitSuggestionsSettled(in: app)
        func mixedPair() throws -> (String, XCUIElementSnapshot, XCUIElementSnapshot)? {
            let categories = try FestivalApp.snapshotNodes(in: list) { $0.identifier.hasPrefix("fst.suggestions.category.") }
            for category in categories {
                let rows = FestivalApp.nodes(in: category) {
                    $0.elementType == .button && $0.identifier.hasPrefix("fst.suggestions.row.") && $0.identifier.contains("|")
                }
                if let first = rows.first, let other = rows.dropFirst().first(where: {
                    $0.identifier.split(separator: "|").last != first.identifier.split(separator: "|").last
                }) { return (category.identifier, first, other) }
            }
            return nil
        }
        let (categoryID, first, other) = try XCTUnwrap(mixedPair(), "Fixture did not emit a mixed-instrument category")
        let instrumentID = try XCTUnwrap(first.identifier.split(separator: "|").last.map(String.init))
        let category = list.descendants(matching: .any).matching(identifier: categoryID).firstMatch
        let hidden = category.buttons.matching(identifier: first.identifier).firstMatch
        let retained = category.buttons.matching(identifier: other.identifier).firstMatch
        XCTAssertTrue(hidden.exists && retained.exists)

        let filter = app.buttons["fst.suggestions.filter-button"]
        XCTAssertTrue(filter.isHittable)
        filter.tap()
        let selected = app.switches["fst.suggestions.filter.instrument.\(instrumentID)"]
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        let bass = app.switches["fst.suggestions.filter.instrument.Solo_Bass"]
        let drums = app.switches["fst.suggestions.filter.instrument.Solo_Drums"]
        XCTAssertTrue(bass.isHittable && drums.isHittable)
        XCTAssertTrue(drums.label.hasPrefix("Drums"))
        XCTAssertGreaterThanOrEqual(drums.frame.height, 56)
        XCTAssertEqual(drums.frame.minY - bass.frame.minY, 58, accuracy: 1)
        XCTAssertEqual(selected.value as? String, "1")
        selected.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(selected.value as? String, "0")
        app.buttons["fst.suggestions.filter.done"].tap()

        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: hidden)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed, "The existing card still speaks the excluded row")
        for _ in 0..<4 where !retained.isHittable { list.swipeUp(velocity: .slow) }
        XCTAssertTrue(retained.isHittable, "The remaining row of the same mixed card should stay accessible")
        XCTAssertEqual(retained.label, other.label)
    }

    /// The Instrument-Specific section is the shared InstrumentSelector (deferred mode,
    /// web): nothing selected on open and no per-instrument toggles; choosing an
    /// instrument (a circle, or the compact centre after cycling) reveals its toggles.
    ///
    @MainActor
    func testSuggestionsFilterInstrumentSelectorRevealsPerInstrumentToggles() {
        continueAfterFailure = false
        let app = launchFilterFixture()
        let form = openFilter(in: app)

        let prefix = "fst.suggestions.filter.instrument-picker"
        let lead = app.buttons["\(prefix).Solo_Guitar"]
        let centre = app.buttons["\(prefix).centre"]
        reveal([lead, centre], in: form)
        let isCompact = !lead.isHittable
        let selection = isCompact ? centre : lead
        let chart = isCompact ? "Solo_Bass" : "Solo_Guitar"
        let firstToggle = app.switches["fst.suggestions.filter.type.\(chart).nearFC"]
        XCTAssertFalse(firstToggle.exists, "Per-instrument toggles showed before a choice")
        XCTAssertFalse(selection.isSelected)
        if isCompact {
            app.buttons["\(prefix).next"].tap()
            XCTAssertEqual(centre.label, "Bass")
            XCTAssertFalse(centre.isSelected)
            XCTAssertFalse(firstToggle.exists, "A preview opened the chart's switches")
        }
        selection.tap()
        XCTAssertTrue(firstToggle.waitForExistence(timeout: 5), "Choosing a chart did not reveal its toggles")
        reveal([firstToggle], in: form)
        XCTAssertTrue(selection.isSelected)
        XCTAssertEqual(firstToggle.label, "Near FC")
        XCTAssertGreaterThanOrEqual(firstToggle.frame.width, 44)
        XCTAssertGreaterThanOrEqual(firstToggle.frame.height, 44)
        XCTAssertGreaterThan(firstToggle.frame.midY, selection.frame.midY)
        record(app, name: "suggestions-filter-instrument-selector")
        reveal([selection], in: form, scrollingUp: false)
        selection.tap()
        XCTAssertTrue(firstToggle.waitForNonExistence(timeout: 5), "Clearing the chart did not hide its toggles")
        XCTAssertFalse(selection.isSelected)
        app.buttons["fst.suggestions.filter.done"].tap()
    }

    /// Launch a selected player on Suggestions, optionally with two visible charts to
    /// put General near the top at both Dynamic Type sizes.
    @MainActor
    private func launchFilterFixture(category: String? = nil) -> XCUIApplication {
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        app.launchEnvironment["FST_DEBUG_ROUTE"] = "suggestions"
        if let category {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", category]
            for name in ["Drums", "Vocals", "ProLead", "ProBass", "Karaoke", "ProCymbals", "ProDrums"] {
                app.launchArguments += ["-fst.settings.show\(name)", "NO"]
            }
            app.launchArguments += ["-fst.settings.showLead", "YES", "-fst.settings.showBass", "YES"]
        }
        app.launch()
        XCTAssertTrue(awaitSuggestionsSettled(in: app).exists)
        return app
    }

    /// Open the page tool directly or through folded Duo's native toolbar overflow.
    @MainActor
    private func openFilter(in app: XCUIApplication) -> XCUIElement {
        ShellUITestSupport.tapToolbarItem(
            "fst.suggestions.filter-button", overflowLabels: ["Filter", "Filter Suggestions"], in: app
        )
        XCTAssertTrue(app.buttons["fst.suggestions.filter.done"].waitForExistence(timeout: 10))
        let form = app.descendants(matching: .any).matching(identifier: "fst.suggestions.filter.form").firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 10))
        return form
    }

    /// On the folded Duo rail, Suggestions' shared Filter tool gains a visible label
    /// only while the standard-size capsule still fits; AX3 returns to the icon.
    @MainActor
    func testDuoSuggestionsFilterShowsOnlyFittingLabel() throws {
        continueAfterFailure = false
        for (category, labelled) in [
            (nil, true),
            ("UICTContentSizeCategoryAccessibilityXL", false),
        ] {
            let app = launchFilterFixture(category: category)
            defer { app.terminate() }
            let filter = app.buttons["fst.suggestions.filter-button"]
            XCTAssertTrue(filter.waitForExistence(timeout: FestivalApp.budget(10)))
            try XCTSkipUnless(
                app.windows.firstMatch.frame.width > 450,
                "The labelled tool is specific to the folded iPhone Duo rail"
            )
            XCTAssertEqual(filter.label, "Filter")
            XCTAssertGreaterThanOrEqual(filter.frame.width, 43.5)
            XCTAssertGreaterThanOrEqual(filter.frame.height, 43.5)
            if labelled {
                XCTAssertGreaterThan(filter.frame.width, filter.frame.height + 4)
            } else {
                XCTAssertLessThanOrEqual(abs(filter.frame.width - filter.frame.height), 1)
            }
            ShellUITestSupport.tapToolbarItem(
                "fst.suggestions.filter-button",
                overflowLabels: ["Filter", "Filter Suggestions"],
                in: app
            )
            XCTAssertTrue(app.buttons["fst.suggestions.filter.done"].waitForExistence(timeout: 10))
            app.buttons["fst.suggestions.filter.done"].tap()
            record(
                app,
                name: labelled ? "suggestions-filter-duo-label" : "suggestions-filter-duo-ax3"
            )
        }
    }

    /// Scroll the sheet's Form until a target (or its compact equivalent) is hittable.
    @MainActor
    private func reveal(_ targets: [XCUIElement], in form: XCUIElement, scrollingUp: Bool = true) {
        for _ in 0..<12 {
            if targets.contains(where: \.isHittable) { return }
            if scrollingUp { form.swipeUp() } else { form.swipeDown() }
        }
        XCTAssertTrue(targets.contains(where: \.isHittable), "\(targets.map(\.identifier)) not reachable in Filter")
    }

    /// With horizontal tab chrome, Filter stays in its own 44 pt circle above the tab
    /// bar while Notifications and Profile stay grouped in the navigation bar.
    ///
    /// Scrolling needs a populated mix: pass a richer catalogue as
    /// `TEST_RUNNER_FST_SONGS_SCROLL_FIXTURE_URL` (`mock_service.py --large-catalogue`);
    /// the two-song default checks only the top state.
    ///
    /// - Throws: A skip outside a horizontal-tab layout.
    @MainActor
    func testSuggestionsFilterFloatsWhileAccountItemsStayInTheBar() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        if let base = ProcessInfo.processInfo.environment["FST_SONGS_SCROLL_FIXTURE_URL"] {
            app.launchEnvironment["FST_API_BASE_URL"] = base
        }
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        app.launch()
        let settled = awaitSuggestionsSettled(in: app)
        let tabBar = app.tabBars.firstMatch
        try XCTSkipUnless(tabBar.exists && tabBar.frame.width > tabBar.frame.height * 2, "Needs a horizontal tab bar")
        let bar = app.navigationBars.firstMatch
        let filter = app.buttons["fst.suggestions.filter-button"]
        let accountIDs = bar.buttons["fst.shell.notifications"].exists
            ? ["fst.shell.notifications", "fst.shell.profile"]
            : ["fst.shell.profile"]
        func assertPlacement(_ state: String) {
            for id in accountIDs {
                let control = bar.buttons[id]
                XCTAssertTrue(control.waitForExistence(timeout: 10), "\(id) missing \(state)")
                XCTAssertTrue(control.isHittable, "\(id) not hittable \(state)")
            }
            XCTAssertTrue(filter.waitForExistence(timeout: 10), "Filter missing \(state)")
            XCTAssertTrue(filter.isHittable)
            XCTAssertEqual(filter.label, "Filter")
            XCTAssertGreaterThanOrEqual(filter.frame.width, 44)
            XCTAssertGreaterThanOrEqual(filter.frame.height, 44)
            XCTAssertGreaterThan(filter.frame.minY, bar.frame.maxY)
            XCTAssertLessThanOrEqual(filter.frame.maxY, tabBar.frame.minY + 1)
        }
        assertPlacement("at the top")
        if settled.identifier == "fst.suggestions.list", settled.isHittable, !settled.frame.isEmpty {
            let initial = filter.frame
            settled.swipeUp()
            settled.swipeUp()
            assertPlacement("while scrolled")
            XCTAssertEqual(filter.frame.minY, initial.minY, accuracy: 1)
        }
        filter.tap()
        let close = app.buttons["fst.suggestions.filter.done"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        XCTAssertFalse(filter.isHittable, "The sheet covers the page tool")
        close.tap()
        assertPlacement("after dismissing the filter")
    }

    /// Returning to the top rematerializes Suggestions' system title without covering
    /// the leading visible row. The page's base scroller is hidden, so this is the collection's
    /// native title/scroll-edge seam (UIKit, scroll-edge R6).
    @MainActor
    func testSuggestionsReturnToTopKeepsTheLargeTitleClearAtAX5() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        if let base = ProcessInfo.processInfo.environment["FST_SONGS_SCROLL_FIXTURE_URL"] {
            app.launchEnvironment["FST_API_BASE_URL"] = base
        }
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        defer { app.terminate() }
        try assertSuggestionsReturnToTopKeepsTheLargeTitleClear(in: app)
    }

    /// The leading row visible when the title returns clears it without requiring
    /// a reverse swipe all the way to the catalogue start.
    @MainActor
    private func assertSuggestionsReturnToTopKeepsTheLargeTitleClear(in app: XCUIApplication) throws {
        let list = app.descendants(matching: .any).matching(identifier: "fst.suggestions.list").firstMatch
        try XCTSkipUnless(list.waitForExistence(timeout: 20), "The fixture did not produce a Suggestions list")
        XCTAssertTrue(list.isHittable, "The Suggestions list is not reachable for reverse scrolling")
        // Keep the audit out of the live reverse-scroll state used for hit testing.
        try app.performAccessibilityAudit(for: [.hitRegion, .textClipped, .sufficientElementDescription])
        let navigation = app.navigationBars.firstMatch
        let title = navigation.staticTexts.matching(NSPredicate(format: "label == %@", "Suggestions")).firstMatch
        let window = app.windows.firstMatch.frame
        let categories = { try FestivalApp.snapshotNodes(in: list) {
            $0.identifier.hasPrefix("fst.suggestions.category.") && !$0.frame.isEmpty && $0.frame.intersects(window)
        } }
        let initial = try categories().min { $0.frame.minY < $1.frame.minY }
        let first = try XCTUnwrap(initial, "No Suggestions category before scrolling")
        for _ in 0..<3 { list.swipeUp(velocity: .slow) }
        let scrolled = try categories().first { $0.identifier == first.identifier }
        if let scrolled {
            XCTAssertLessThan(scrolled.frame.minY, first.frame.minY - 1, "The Suggestions list never moved")
        }
        var leadingVisible: (
            row: XCUIElementSnapshot,
            painted: CGRect,
            viewport: CGRect,
            rows: [XCUIElementSnapshot]
        )?
        for _ in 0..<8 {
            list.swipeDown(velocity: .slow)
            guard title.exists else { continue }
            let content = list.frame.intersection(window)
            let top = max(content.minY, navigation.frame.maxY)
            guard !content.isNull, top < content.maxY else { continue }
            let viewport = CGRect(
                x: content.minX, y: top, width: content.width, height: content.maxY - top
            )
            let rows = try FestivalApp.snapshotNodes(in: list) {
                $0.elementType == .button
                    && $0.identifier.hasPrefix("fst.suggestions.row.")
                    && !$0.frame.isEmpty
                    && $0.frame.intersects(viewport)
            }
            // An offscreen AX remnant or a sliver at the scroll edge isn't a row target.
            let targets = rows.filter {
                // Tapping the row itself uses its centre, not the centre of the exposed sliver.
                let hitArea = CGRect(x: $0.frame.midX - 22, y: $0.frame.midY - 22, width: 44, height: 44)
                return viewport.contains(hitArea) && $0.frame.contains(hitArea)
            }.sorted {
                $0.frame.minY < $1.frame.minY
            }
            if let row = targets.first(where: { reachableSuggestionRow($0, in: list) != nil }) {
                leadingVisible = (row, row.frame.intersection(viewport), viewport, rows)
            }
            if leadingVisible != nil { break }
        }
        let leading = try XCTUnwrap(
            leadingVisible, "No Suggestions row became visible while the title returned"
        )
        XCTAssertTrue(title.waitForExistence(timeout: 5), "Suggestions title did not return")
        XCTAssertFalse(leading.row.label.isEmpty, "The leading visible Suggestions row has no name")
        let hierarchy = leading.rows.map { row in
            let painted = row.frame.intersection(leading.viewport)
            return "button id='\(row.identifier)' label='\(row.label)' frame=\(row.frame) painted=\(painted)"
        }.joined(separator: "\n")
        XCTContext.runActivity(named: "suggestions-return-to-top-ax5-painted-region") { activity in
            let attachment = XCTAttachment(string: """
            window=\(window)
            navigation=\(navigation.frame)
            title=\(title.frame)
            list=\(list.frame)
            paintedViewport=\(leading.viewport)
            leadingID=\(leading.row.identifier)
            leadingFrame=\(leading.row.frame)
            leadingPainted=\(leading.painted)
            rows:
            \(hierarchy)
            """)
            attachment.name = "suggestions-return-to-top-ax5-geometry"
            attachment.lifetime = .keepAlways
            activity.add(attachment)
        }
        record(app, name: "suggestions-return-to-top-ax5")
        let titleReading = RecognizedText.recognize(title, label: "Suggestions", frame: title.frame)
        XCTAssertTrue(RecognizedText.showsWhole("Suggestions", in: titleReading.text),
                      "The returned title did not paint in full")
        let namedRow = try XCTUnwrap(
            reachableSuggestionRow(leading.row, in: list),
            "The painted row is no longer reachable: \(leading.row.identifier) \(leading.row.frame)"
        )
        namedRow.tap()
        let hero = app.descendants(matching: .any)["fst.song-detail.hero-title"]
        XCTAssertTrue(hero.waitForExistence(timeout: FestivalApp.budget(15)),
                      "The leading visible row did not open Song Detail")
        let songTitle = try XCTUnwrap(leading.row.label.components(separatedBy: ", ").first)
        XCTAssertTrue(hero.label.hasPrefix("\(songTitle), "), "Tapped \(leading.row.label), but opened \(hero.label)")
        record(app, name: "suggestions-return-to-top-ax5-song-detail")
    }

    /// Resolve the same named row at its captured location, even if another category repeats its song.
    @MainActor
    private func reachableSuggestionRow(_ row: XCUIElementSnapshot, in list: XCUIElement) -> XCUIElement? {
        list.buttons.matching(identifier: row.identifier).allElementsBoundByIndex.first {
            guard $0.exists, $0.isHittable, $0.label == row.label else { return false }
            let frame = $0.frame
            return abs(frame.midX - row.frame.midX) < 1 && abs(frame.midY - row.frame.midY) < 1
        }
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// Run the reverse-scroll title journey against the real unfolded Duo hinge and window.
    @MainActor
    func testSuggestionsReturnToTopKeepsTheLargeTitleClearAtAX5OnPhysicalUnfoldedDuo() throws {
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        try withPhysicalUnfoldedDuo(
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        ) { app in
            try assertSuggestionsReturnToTopKeepsTheLargeTitleClear(in: app)
        }
    }
    #endif

    /// Scroll the populated mix at both speeds and observe more cards than fit in the
    /// first batch. If the mix ends, verify that it can restart.
    ///
    /// - Throws: A load-more trigger that never fires despite enough rows to need it.
    @MainActor
    func testSuggestionsIncrementalLoadWhenMixIsLargeEnough() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        let largeCatalogue = ProcessInfo.processInfo.environment["FST_SONGS_SCROLL_FIXTURE_URL"]
        if let largeCatalogue { app.launchEnvironment["FST_API_BASE_URL"] = largeCatalogue }
        app.launchEnvironment["FST_DEBUG_PROFILE"] = largeCatalogue == nil
            ? "fixture-player-1:Fixture Player 1"
            : "fixture-suggestions-dense:Dense Suggestions"
        app.launch()
        defer { app.terminate() }
        try assertSuggestionsIncrementalLoadWhenMixIsLargeEnough(in: app, largeCatalogue: largeCatalogue)
    }

    /// A delayed local batch exposes the inset-backed footer, then hands off to new rows.
    @MainActor
    func testLoadMoreFooterShowsSpinnerThenFadesInRows() throws {
        continueAfterFailure = false
        let app = try delayedLoadMoreApp(
            profile: "fixture-suggestions-dense:Dense Suggestions",
            delayMilliseconds: 30_000
        )
        app.launch()
        defer { app.terminate() }

        let list = awaitSuggestionsSettled(in: app)
        XCTAssertEqual(list.identifier, "fst.suggestions.list")
        let categoryQuery = list.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.suggestions.category."))
        let before = Set(categoryQuery.allElementsBoundByIndex.map(\.identifier))
        let indicator = app.activityIndicators["fst.suggestions.loading-more"]
        for _ in 0..<24 {
            if indicator.exists,
               list.frame.intersection(app.windows.firstMatch.frame).contains(
                   CGPoint(x: indicator.frame.midX, y: indicator.frame.midY)
               ) {
                break
            }
            list.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(indicator.waitForExistence(timeout: FestivalApp.budget(3)),
                      "The delayed continuation never exposed its busy indicator")
        XCTAssertEqual(indicator.label, "Loading more suggestions")
        let listFrame = list.frame.intersection(app.windows.firstMatch.frame)
        let indicatorFrame = indicator.frame
        XCTAssertTrue(listFrame.contains(CGPoint(x: indicatorFrame.midX, y: indicatorFrame.midY)))
        XCTAssertEqual(indicatorFrame.midX, listFrame.midX, accuracy: 1)
        record(app, name: "suggestions-load-more-spinner")

        XCTAssertTrue(indicator.waitForNonExistence(timeout: FestivalApp.budget(40)))
        let landed = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                categoryQuery.allElementsBoundByIndex.contains {
                    !before.contains($0.identifier)
                }
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [landed], timeout: FestivalApp.budget(3)), .completed)
        XCTAssertFalse(app.buttons["fst.suggestions.start-new-mix"].exists)
        record(app, name: "suggestions-load-more-landed")
    }

    /// Exhaustion hands the slot over to Start New Mix rather than removing the list footer silently.
    @MainActor
    func testLoadMoreFooterEndsWithStartNewMix() throws {
        continueAfterFailure = false
        let app = try delayedLoadMoreApp(
            profile: "fixture-player-1:Fixture Player 1",
            delayMilliseconds: 30_000
        )
        app.launch()
        defer { app.terminate() }

        let list = awaitSuggestionsSettled(in: app)
        try XCTSkipUnless(list.identifier == "fst.suggestions.list",
                          "This catalogue did not generate a finite fixture mix")
        let indicator = app.activityIndicators["fst.suggestions.loading-more"]
        let start = app.buttons["fst.suggestions.start-new-mix"]
        var sawSpinner = false
        for _ in 0..<48 where !start.isHittable {
            list.swipeUp(velocity: .fast)
            if indicator.exists {
                sawSpinner = true
                _ = indicator.waitForNonExistence(timeout: FestivalApp.budget(3))
            }
        }
        XCTAssertTrue(sawSpinner, "The finite mix exhausted without showing load-more progress")
        XCTAssertTrue(start.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertTrue(start.isHittable)
        XCTAssertFalse(indicator.exists)
        record(app, name: "suggestions-load-more-exhausted")
    }

    /// The generated look-ahead keeps ordinary fast flicks away from the loading footer.
    @MainActor
    func testFastScrollRarelyReachesEnd() throws {
        continueAfterFailure = false
        let app = try delayedLoadMoreApp(
            profile: "fixture-suggestions-dense:Dense Suggestions",
            delayMilliseconds: nil
        )
        app.launch()
        defer { app.terminate() }

        let list = awaitSuggestionsSettled(in: app)
        XCTAssertEqual(list.identifier, "fst.suggestions.list")
        let indicator = app.activityIndicators["fst.suggestions.loading-more"]
        var samples = 0
        for _ in 0..<12 {
            list.swipeUp(velocity: .fast)
            if indicator.exists { samples += 1 }
        }
        XCTAssertLessThanOrEqual(samples, 1, "Fast scrolling repeatedly outran the rendered runway")
    }

    /// Launch Suggestions against the dense loopback fixture with a local generation delay.
    @MainActor
    private func delayedLoadMoreApp(
        profile: String,
        delayMilliseconds: Int? = 5_000
    ) throws -> XCUIApplication {
        guard let origin = ProcessInfo.processInfo.environment["FST_SONGS_SCROLL_FIXTURE_URL"]
            ?? ProcessInfo.processInfo.environment["TEST_RUNNER_FST_SONGS_SCROLL_FIXTURE_URL"]
        else {
            throw XCTSkip("Set FST_SONGS_SCROLL_FIXTURE_URL to mock_service.py --large-catalogue")
        }
        let components = try XCTUnwrap(URLComponents(string: origin))
        XCTAssertEqual(components.scheme, "http")
        XCTAssertEqual(components.host, "127.0.0.1")
        XCTAssertNotNil(components.port)
        let app = fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = origin
        app.launchEnvironment["FST_DEBUG_PROFILE"] = profile
        app.launchEnvironment["FST_DEBUG_TAB"] = "suggestions"
        if let delayMilliseconds {
            app.launchEnvironment["FST_DEBUG_SUGGESTIONS_BATCH_DELAY_MS"] = "\(delayMilliseconds)"
            app.launchEnvironment["FST_DEBUG_SUGGESTIONS_FORCE_BOUNDARY"] = "1"
        }
        return app
    }

    /// Appending after a sheet closes preserves the first card's row identities and reading
    /// order, and fast scrolling reaches categories beyond the initial batch.
    @MainActor
    func testFastContinuationPreservesFirstCardAcrossFilterSheet() throws {
        continueAfterFailure = false
        let origin = try XCTUnwrap(ProcessInfo.processInfo.environment["FST_SONGS_SCROLL_FIXTURE_URL"])
        let url = try XCTUnwrap(URLComponents(string: origin))
        XCTAssertEqual(url.scheme, "http")
        XCTAssertEqual(url.host, "127.0.0.1")
        XCTAssertNotNil(url.port)

        let app = fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = origin
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-suggestions-dense:Dense Suggestions"
        app.launchArguments += ["-fst.suggestions.filter", ""]
        app.launch()
        defer { app.terminate() }

        let list = awaitSuggestionsSettled(in: app)
        XCTAssertEqual(list.identifier, "fst.suggestions.list")
        let categoryQuery = list.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.suggestions.category."))
        let first = categoryQuery.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        let firstID = first.identifier
        let firstCard = list.descendants(matching: .any).matching(identifier: firstID).firstMatch
        let initialRows = try FestivalApp.snapshotNodes(in: firstCard) {
            $0.elementType == .button && $0.identifier.hasPrefix("fst.suggestions.row.")
        }
        XCTAssertFalse(initialRows.isEmpty)
        let initialIDs = initialRows.map(\.identifier)
        let initialLabels = initialRows.map(\.label)
        XCTAssertTrue(initialRows.allSatisfy { !$0.label.isEmpty && $0.frame.height >= 44 && $0.frame.width >= 44 })
        XCTAssertEqual(initialRows.map(\.frame.minY), initialRows.map(\.frame.minY).sorted())

        _ = openFilter(in: app)
        let done = app.buttons["fst.suggestions.filter.done"]
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10))

        var seen = Set<String>()
        for _ in 0..<14 {
            let categories = try FestivalApp.snapshotNodes(in: list) {
                $0.identifier.hasPrefix("fst.suggestions.category.")
            }
            seen.formUnion(categories.map(\.identifier))
            if app.buttons["fst.suggestions.start-new-mix"].exists { break }
            list.swipeUp(velocity: .fast)
        }
        XCTAssertGreaterThan(seen.count, 10, "Fast scrolling did not reach a continuation batch after the sheet")

        for _ in 0..<18 where !firstCard.isHittable {
            list.swipeDown(velocity: .fast)
        }
        XCTAssertTrue(firstCard.isHittable, "The original first card did not return")
        let returnedRows = try FestivalApp.snapshotNodes(in: firstCard) {
            $0.elementType == .button && $0.identifier.hasPrefix("fst.suggestions.row.")
        }
        XCTAssertEqual(returnedRows.map(\.identifier), initialIDs)
        XCTAssertEqual(returnedRows.map(\.label), initialLabels)
        XCTAssertEqual(returnedRows.map(\.frame.minY), returnedRows.map(\.frame.minY).sorted())
        record(app, name: "suggestions-fast-continuation-return")
    }

    #if FST_UIKIT_PORT
    /// A recycled song beyond the first compact batch remains a named, full-height button opening the song it displays.
    @MainActor
    func testCompactContinuationSongOpensItsCurrentDetail() throws {
        let origin = try XCTUnwrap(ProcessInfo.processInfo.environment["FST_SONGS_SCROLL_FIXTURE_URL"])
        let components = try XCTUnwrap(URLComponents(string: origin))
        try XCTSkipUnless(components.scheme == "http" && components.host == "127.0.0.1", "Requires the dense loopback catalogue")
        let app = fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = origin
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-suggestions-dense:Dense Suggestions"
        app.launch()
        defer { app.terminate() }
        let list = awaitSuggestionsSettled(in: app)
        XCTAssertEqual(list.identifier, "fst.suggestions.list")
        var target: XCUIElementSnapshot?
        for _ in 0..<18 {
            list.swipeUp(velocity: .fast)
            let safe = list.frame.intersection(app.windows.firstMatch.frame).insetBy(dx: 4, dy: 110)
            let cells = try FestivalApp.snapshotNodes(in: list) { $0.elementType == .cell && safe.intersects($0.frame) }
            for cell in cells {
                // First-batch cells contain entire named category cards; a continuation song occupies its own cell.
                guard FestivalApp.nodes(in: cell, where: { $0.identifier.hasPrefix("fst.suggestions.category.") }).isEmpty else { continue }
                let rows = FestivalApp.nodes(in: cell) { $0.elementType == .button && $0.identifier.hasPrefix("fst.suggestions.row.") }
                if rows.count == 1, let row = rows.first, safe.contains(CGPoint(x: row.frame.midX, y: row.frame.midY)) {
                    target = row
                    break
                }
            }
            if target != nil { break }
        }
        let row = try XCTUnwrap(target, "Expected to reach an individual continuation song outside the first batch")
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        XCTAssertFalse(row.label.isEmpty)
        try XCTUnwrap(reachableSuggestionRow(row, in: list)).tap()
        let hero = app.descendants(matching: .any)["fst.song-detail.hero-title"].firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 12))
        XCTAssertFalse(hero.label.isEmpty)
        let title = try XCTUnwrap(row.label.components(separatedBy: ", ").first)
        XCTAssertTrue(hero.label.hasPrefix("\(title), "), "Tapped \(row.label) but opened \(hero.label)")
    }
    #endif

    /// Exercise mixed-speed scrolling and Start New Mix in one already launched app.
    @MainActor
    private func assertSuggestionsIncrementalLoadWhenMixIsLargeEnough(
        in app: XCUIApplication, largeCatalogue: String?
    ) throws {
        let settled = awaitSuggestionsSettled(in: app)
        if largeCatalogue != nil {
            XCTAssertEqual(settled.identifier, "fst.suggestions.list", "The large catalogue must populate the mix")
        }
        guard settled.identifier == "fst.suggestions.list" else {
            throw XCTSkip(
                "Fixture mix produced no categories for fixture-player-1; a richer "
                    + "catalogue fixture is needed to exercise incremental loading"
            )
        }
        let list = settled
        let categories = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.suggestions.category."))
        var seen = Set(categories.allElementsBoundByIndex.map(\.identifier))
        let startNewMix = app.buttons["fst.suggestions.start-new-mix"]
        for index in 0..<16 {
            if startNewMix.exists { break }
            list.swipeUp(velocity: index.isMultiple(of: 2) ? .slow : .fast)
            seen.formUnion(categories.allElementsBoundByIndex.map(\.identifier))
        }
        if largeCatalogue != nil {
            XCTAssertGreaterThan(seen.count, 10, "The scroll must expose at least one continuation batch")
        } else {
            try XCTSkipUnless(seen.count > 10, "Use --large-catalogue to exercise a continuation batch")
        }
        // One more drag lifts the footer clear of the tab bar.
        if startNewMix.exists && !startNewMix.isHittable { list.swipeUp() }
        record(app, name: "suggestions-list-scrolled")
        if startNewMix.exists {
            XCTAssertTrue(startNewMix.isHittable)
            startNewMix.tap()
            // A new mix regenerates behind the page spinner before the list returns.
            let restarted = awaitSuggestionsSettled(in: app)
            XCTAssertEqual(restarted.identifier, "fst.suggestions.list")
            let regenerated = categories.firstMatch
            XCTAssertTrue(regenerated.waitForExistence(timeout: 10), "The replacement mix never drew a category")
            record(app, name: "suggestions-mix-restarted")
        }
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// Run the mixed-speed incremental journey on the physical unfolded Duo.
    @MainActor
    func testSuggestionsIncrementalLoadWhenMixIsLargeEnoughOnPhysicalUnfoldedDuo() throws {
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        try withPhysicalUnfoldedDuo { app in
            try assertSuggestionsIncrementalLoadWhenMixIsLargeEnough(
                in: app,
                largeCatalogue: ProcessInfo.processInfo.environment["FST_SONGS_SCROLL_FIXTURE_URL"]
                    ?? ProcessInfo.processInfo.environment["TEST_RUNNER_FST_SONGS_SCROLL_FIXTURE_URL"]
            )
        }
    }

    /// Open the lit inner landscape on an opted-in Duo and restore its original pose.
    ///
    /// - Parameters:
    ///   - arguments: Additional launch arguments.
    ///   - body: Assertions in the running Suggestions app.
    @available(iOS 27.3, *)
    @MainActor
    private func withPhysicalUnfoldedDuo(
        arguments: [String] = [], body: (XCUIApplication) throws -> Void
    ) throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo with the large-catalogue fixture"
        )
        guard let origin = environment["FST_SONGS_SCROLL_FIXTURE_URL"]
            ?? environment["TEST_RUNNER_FST_SONGS_SCROLL_FIXTURE_URL"]
        else {
            throw XCTSkip("Set TEST_RUNNER_FST_SONGS_SCROLL_FIXTURE_URL to mock_service.py --large-catalogue")
        }
        let fixture = try XCTUnwrap(URLComponents(string: origin))
        try XCTSkipUnless(
            fixture.scheme == "http" && (fixture.host == "127.0.0.1" || fixture.host == "localhost")
                && fixture.port != nil,
            "The physical Duo journey requires an owned loopback large-catalogue fixture"
        )

        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge, "The Duo simulator has no XCUIHinge")
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        let app = fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = origin
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        app.launchArguments += arguments
        defer {
            app.terminate()
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }

        device.orientation = .portrait
        hinge.angle = .pi
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            abs(hinge.angle - .pi) < 0.05
                && abs(window.frame.width - 951) < 1
                && abs(window.frame.height - 669) < 1
        }, "Expected the physical 951x669 inner landscape window, got \(window.frame) at \(hinge.angle) rad")
        try body(app)
    }

    /// Song buttons and the scrolling viewport stay beside either system rail after rotation or folding.
    @MainActor
    func testDuoSuggestionsRespectSystemRailAcrossPoses() throws {
        guard #available(iOS 27.3, *) else { throw XCTSkip("Requires the Duo hinge") }
        try assertRailClearance(at: .large)
    }

    /// The same native song row loses fine detail behind the heading, not in the clear viewport.
    @MainActor
    func testDuoSuggestionsPaintTheNativeHeaderEdge() throws {
        guard #available(iOS 27.3, *) else { throw XCTSkip("Requires the Duo hinge") }
        try withPhysicalUnfoldedDuo { app in
            let list = app.descendants(matching: .any)["fst.suggestions.list"].firstMatch
            XCTAssertTrue(list.waitForExistence(timeout: 20))
            let window = app.windows.firstMatch.frame
            let title = app.navigationBars.staticTexts["Suggestions"].firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 10))
            let titleFrame = title.frame
            let candidates = try FestivalApp.snapshotNodes(in: list) {
                $0.elementType == .button && $0.identifier.hasPrefix("fst.suggestions.row.") &&
                    $0.frame.midX > window.midX && $0.frame.minY > titleFrame.maxY + 10 &&
                    $0.frame.midY < window.midY
            }
            let item = try XCTUnwrap(candidates.first)
            let row = try XCTUnwrap(reachableSuggestionRow(item, in: list))
            let name = row.label
            XCTAssertFalse(name.isEmpty)
            XCTAssertGreaterThanOrEqual(row.frame.height, 44)
            @MainActor func detail() throws -> Double {
                let band = CGRect(x: row.frame.minX + 16, y: row.frame.midY - 15, width: row.frame.width - 32, height: 30)
                let image = try SongsUITestSupport.uprightDuoBitmap(app.screenshot(), window: window)
                let scale = CGFloat(image.width) / window.width
                let crop = try XCTUnwrap(image.cropping(to: band.offsetBy(dx: -window.minX, dy: -window.minY)
                    .applying(CGAffineTransform(scaleX: scale, y: scale)).integral))
                let pixels = try SongsUITestSupport.bitmapPixels(crop)
                let step = max(1, Int(scale.rounded()))
                var total = 0
                for y in 0..<crop.height {
                    for x in step..<crop.width {
                        let i = (y * crop.width + x) * 4
                        total += abs(Int(pixels[i + 1]) - Int(pixels[i + 1 - step * 4]))
                    }
                }
                return Double(total) / Double((crop.width - step) * crop.height)
            }
            let clear = try detail()
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.65))
            let dy = titleFrame.midY - row.frame.midY
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: dy)),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
            XCTAssertTrue(title.exists)
            XCTAssertEqual(row.frame.midY, title.frame.midY, accuracy: 16)
            XCTAssertEqual(row.label, name)
            let under = try detail()
            record(app, name: "suggestions-row-under-native-header")
            XCTAssertGreaterThan(clear, 2, "The fixture row must have visible detail before scrolling")
            XCTAssertLessThan(under, clear * 0.85, "The header did not soften the passing row (\(under) vs \(clear))")
        }
    }

    /// At AX5 the enlarged song buttons remain beside either rail and Filter stays reachable.
    @MainActor
    func testDuoSuggestionsRespectEitherRailAtAX5() throws {
        guard #available(iOS 27.3, *) else { throw XCTSkip("Requires the Duo hinge") }
        try assertRailClearance(at: .accessibilityExtraExtraExtraLarge)
    }

    @available(iOS 27.3, *)
    @MainActor
    private func assertRailClearance(at textSize: UIContentSizeCategory) throws {
        try withPhysicalUnfoldedDuo(arguments: ["-UIPreferredContentSizeCategoryName", textSize.rawValue]) { app in
            let device = XCUIDevice.shared
            let hinge = try XCTUnwrap(device.hinge)
            let list = app.collectionViews["fst.suggestions.list"]
            let window = app.windows.firstMatch
            let poses: [(String, UIDeviceOrientation, CGFloat, CGSize)] = [
                ("flat", .portrait, .pi, CGSize(width: 951, height: 669)),
                ("book", .portrait, .pi / 2, CGSize(width: 951, height: 669)),
                ("cover", .portrait, 0, CGSize(width: 466, height: 678)),
                ("cover-left", .landscapeLeft, 0, CGSize(width: 678, height: 466)),
                ("cover-right", .landscapeRight, 0, CGSize(width: 678, height: 466)),
                ("inner-portrait", .landscapeLeft, .pi, CGSize(width: 669, height: 951)),
                ("partially-folded-portrait", .landscapeLeft, .pi / 2, CGSize(width: 669, height: 951)),
            ]
            var overlaps: [String] = []
            var railSides: Set<String> = []
            for (name, orientation, angle, size) in poses where !textSize.isAccessibilityCategory || name.hasPrefix("cover-") {
                hinge.angle = angle
                device.orientation = orientation
                XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                    abs(hinge.angle - angle) < 0.05 && window.frame.size == size && list.exists
                }, "\(name): the requested Duo viewport was not reached")
                let tab = app.buttons.matching(NSPredicate(format: "label == %@", "Suggestions")).firstMatch
                XCTAssertTrue(tab.waitForExistence(timeout: 10), "\(name): missing native Suggestions tab")
                SongsUITestSupport.waitUntilFrameSettles(tab)
                let viewport = window.frame
                let rows = try FestivalApp.snapshotNodes(in: list) {
                    $0.elementType == .button && $0.identifier.hasPrefix("fst.suggestions.row.")
                        && !$0.frame.isEmpty && viewport.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY))
                }
                XCTAssertFalse(rows.isEmpty, "\(name): no visible song buttons")
                XCTAssertTrue(rows.allSatisfy { !$0.label.isEmpty && $0.frame.height >= 44 }, "\(name): inaccessible song action")
                record(app, name: "suggestions-rail-\(name)-\(textSize.rawValue)")
                XCTContext.runActivity(named: "Rail geometry \(name)") { activity in
                    let attachment = XCTAttachment(string: "\(name): window \(viewport), tab \(tab.frame), list \(list.frame), first row \(rows.first?.frame ?? .zero)")
                    attachment.name = "geometry-\(name)"
                    attachment.lifetime = .keepAlways
                    activity.add(attachment)
                }
                if angle > 0 && size.height > size.width {
                    let filter = app.buttons["fst.suggestions.filter-button"]
                    XCTAssertTrue(filter.isHittable)
                    XCTAssertLessThanOrEqual(filter.frame.maxY, tab.frame.minY + 1)
                } else {
                    let left = tab.frame.midX < window.frame.midX
                    railSides.insert(left ? "left" : "right")
                    let fits: (CGRect) -> Bool = { left ? $0.minX >= tab.frame.maxX - 1 : $0.maxX <= tab.frame.minX + 1 }
                    if !fits(list.frame) || !rows.allSatisfy({ fits($0.frame) }) {
                        overlaps.append("\(name): tab \(tab.frame), list \(list.frame), rows \(rows.map(\.frame))")
                    }
                    if angle == 0 {
                        let row = try XCTUnwrap(rows.first)
                        if abs(row.frame.minX - list.frame.minX - 16) > 1 || abs(list.frame.maxX - row.frame.maxX - 16) > 1 {
                            overlaps.append("\(name): incorrect margins: list \(list.frame), row \(row.frame)")
                        }
                    }
                }
                ShellUITestSupport.tapToolbarItem("fst.suggestions.filter-button", overflowLabels: ["Filter", "Filter Suggestions"], in: app)
                let done = app.buttons["fst.suggestions.filter.done"]
                XCTAssertTrue(done.waitForExistence(timeout: 10), "\(name): Filter must open")
                done.tap()
            }
            XCTAssertEqual(railSides, ["left", "right"])
            XCTAssertTrue(overlaps.isEmpty, overlaps.joined(separator: "\n"))
        }
    }
    #endif

    /// Attach the app's current display to the Xcode result bundle.
    ///
    /// - Parameters:
    ///   - app: Launched Festival fixture app.
    ///   - name: Named page/state for the evidence matrix.
    @MainActor
    private func record(_ app: XCUIApplication, name: String) {
        XCTContext.runActivity(named: name) { activity in
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = name
            screenshot.lifetime = .keepAlways
            activity.add(screenshot)
        }
    }
}
