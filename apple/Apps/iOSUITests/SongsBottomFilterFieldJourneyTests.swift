import XCTest

// MARK: - iPhone Duo bottom Filter Songs field (issue #333, backfilled by #474)

/// The Songs Filter field #333 moved to the bottom of the page on iPhone Duo
/// (`BottomSearchField`), in production chrome: the folded iPhone Duo with its vertical
/// bar, at the standard and the largest accessibility text size. (The simulated Duo window
/// on a plain iPhone keeps the iPhone's tab bar over the field, so it cannot measure it.)
///
/// Each run checks:
/// - name, role and state: one search field named "Filter Songs" (no second, system
///   field in the navigation bar); typing shows one "Clear Search" button that empties
///   the field;
/// - placement and reading order: the field lies in the bottom of the window, inside it,
///   and reads after the navigation bar and the song rows drawn above it;
/// - target size: the field's element spans its capsule (at least 44 pt tall), a tap on
///   the magnifier (the capsule's padding, not the text) focuses it, Clear Search is at
///   least 44 × 44 pt, both are hittable, and the field stays above the keyboard;
/// - text scaling: at AX5 the field grows taller than at the standard size, its text
///   stays whole and Clear Search keeps its target;
/// - the scoped audit checks hit regions, names, Dynamic Type and clipping;
///   the query must also be recognized in rendered pixels at each size.
///
/// The hosted `SongsBottomFilterFieldAccessibilityTests` cover the book pose's right page,
/// AXPress on Clear and the order of field and Clear; `BottomSearchFieldSurfaceRenderTests`
/// cover Reduce Transparency and Increase Contrast.
///
/// Needs `tools/mock_service.py` and the folded Duo:
/// `python3 tools/ios_sim.py uitest --device duo --pose folded --only SongsBottomFilterFieldJourneyTests`
/// (`apple-ci`'s `songs-filter-journeys` duo-folded leg, fixture on the default port 8765;
/// `FST_FIXTURE_URL` points a local run at another port). Elsewhere it skips.
///
/// HIG Search fields: "Place search at the bottom if there's room; this keeps priority
/// search easy to reach"; HIG Text fields: "Display a trailing Clear button"; HIG
/// Accessibility: iOS default control size 44×44 pt.
final class SongsBottomFilterFieldJourneyTests: XCTestCase {
    private static let fieldID = "fst.songs.filter-field"
    private static let clearID = "fst.songs.filter-clear"
    /// `UIContentSizeCategory.accessibilityExtraExtraExtraLarge`.
    private static let ax5 = "UICTContentSizeCategoryAccessibilityXXXL"
    private static let standard = "UICTContentSizeCategoryL"
    /// Typed into the field: matches fixture titles, so the list stays populated.
    private static let query = "Fixture"

    /// The field at the standard text size on the folded Duo.
    @MainActor
    func testBottomFilterFieldIsAccessibleDuoFolded() throws {
        continueAfterFailure = false
        _ = try checkField(typeSize: Self.standard, name: "standard")
    }

    /// The field at AX5 on the folded Duo: it grows past its standard-size height and
    /// keeps every check.
    @MainActor
    func testBottomFilterFieldGrowsAtAX5DuoFolded() throws {
        continueAfterFailure = false
        let standard = try checkField(typeSize: Self.standard, name: "standard")
        let largest = try checkField(typeSize: Self.ax5, name: "ax5")
        XCTAssertGreaterThan(largest.frame.height, standard.frame.height + 4,
                             "the AX5 field \(largest.frame) did not grow past the standard field \(standard.frame)")
        XCTAssertGreaterThanOrEqual(largest.glyphHeight, standard.glyphHeight * RecognizedText.minimumGrowth,
                                    "The rendered query must scale at AX5")
    }

    /// The last catalogue row rests above the field and actions at Large and AX5.
    ///
    /// Requires `tools/mock_service.py --large-catalogue`; the two-song default fixture
    /// does not scroll and skips cleanly rather than masquerading as end-of-list evidence.
    @MainActor
    func testLastSongRowRestsClearOfBottomFilterRowDuoFolded() throws {
        continueAfterFailure = false
        for (typeSize, name) in [(Self.standard, "standard"), (Self.ax5, "ax5")] {
            let app = try launchSongs(typeSize: typeSize)
            defer { app.terminate() }
            let field = app.descendants(matching: .any)[Self.fieldID]
            let window = app.windows.firstMatch.frame
            let beforeScroll = try bottomVisibleRow(in: app, field: field.frame)
            let rail = app.descendants(matching: .any)["fst.songs.section-index"]
            let hasRail = rail.exists && rail.frame.height > 0
            if hasRail {
                rail.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.96)).tap()
                _ = XCTWaiter.wait(for: [XCTestExpectation(description: "rail jump")], timeout: 0.5)
            }
            let initial = try bottomVisibleRow(in: app, field: field.frame)
            var didScroll = Self.rowsMoved(from: beforeScroll, to: initial)
            var previous = initial
            var settled = false
            for pass in 0..<(hasRail ? 15 : 45) {
                let fieldFrame = field.frame
                let navBottom = app.navigationBars.firstMatch.frame.maxY
                let x = fieldFrame.minX + fieldFrame.width * 0.35
                let startY = fieldFrame.minY - 32
                let endY = max(navBottom + 32, window.minY + 120)
                let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: startY))
                let end = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: endY))
                start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
                _ = XCTWaiter.wait(for: [XCTestExpectation(description: "scroll settles")], timeout: 0.35)
                let current = try bottomVisibleRow(in: app, field: field.frame)
                if Self.rowsMoved(from: previous, to: current) {
                    didScroll = true
                    previous = current
                    continue
                }
                if !didScroll {
                    if pass == 0 {
                        let allRows = try allSongRows(in: app)
                        if allRows.allSatisfy({ $0.frame.maxY < field.frame.minY - 80 }) {
                            throw XCTSkip("Catalogue too short to scroll; use mock_service.py --large-catalogue.")
                        }
                    }
                    XCTFail("Songs list did not scroll from \(String(describing: beforeScroll?.identifier)) at \(name)")
                }
                let rowsBelow = try allSongRows(in: app).filter { row in
                    guard let current else { return false }
                    return row.frame.minY > current.frame.minY + 0.5
                }
                if rowsBelow.isEmpty {
                    settled = true
                    break
                }
                previous = current
            }
            XCTAssertTrue(didScroll, "Songs list never scrolled toward the end at \(name)")
            XCTAssertTrue(settled, "Songs did not settle at the end at \(name)")
            let last = try XCTUnwrap(try bottomVisibleRow(in: app, field: field.frame))
            let rowsBelowLast = try allSongRows(in: app).filter { $0.frame.minY > last.frame.minY + 0.5 }
            XCTAssertTrue(rowsBelowLast.isEmpty,
                          "Found song rows below \(last.identifier) at \(name): \(rowsBelowLast.map(\.identifier))")
            if hasRail {
                let adjustable = app.descendants(matching: .any)["fst.songs.section-index.adjustable"]
                if adjustable.exists, let section = adjustable.value as? String, !section.isEmpty {
                    XCTAssertNotEqual(section, "#", "Section index stayed at start section '#' at \(name)")
                }
            }
            let lastRow = app.descendants(matching: .any)[last.identifier]
            let clearance = field.frame.minY - lastRow.frame.maxY
            XCTAssertGreaterThanOrEqual(clearance, 8,
                                        "Last row \(lastRow.frame) is too close to \(field.frame) at \(name)")
            XCTAssertLessThanOrEqual(clearance, 24,
                                     "Last row \(lastRow.frame) did not rest near the bottom chrome \(field.frame) at \(name)")
            XCTAssertGreaterThanOrEqual(lastRow.frame.height, 44)
            XCTAssertTrue(lastRow.isHittable, "Last song row is not hittable at \(name)")
            var identifiers = [last.identifier]
            #if FST_UIKIT_PORT
            identifiers += ["fst.songs.sort", "fst.songs.filter"]
            for identifier in ["fst.songs.sort", "fst.songs.filter"] {
                let action = app.buttons[identifier]
                XCTAssertGreaterThanOrEqual(action.frame.minY - lastRow.frame.maxY, 8,
                                            "Last row \(lastRow.frame) is too close to \(identifier) \(action.frame)")
            }
            #endif
            let (entries, dump) = try walk(app, name: "songs-duo-last-row-\(name)")
            let lastIndex = try XCTUnwrap(entries.firstIndex { $0.identifier == last.identifier })
            let fieldIndex = try XCTUnwrap(entries.firstIndex { $0.identifier == Self.fieldID })
            XCTAssertLessThan(lastIndex, fieldIndex, "Last row reads after the field\n\(dump)")
            #if FST_UIKIT_PORT
            for identifier in ["fst.songs.sort", "fst.songs.filter"] {
                let index = try XCTUnwrap(entries.firstIndex { $0.identifier == identifier })
                XCTAssertLessThan(lastIndex, index, "Last row reads after \(identifier)\n\(dump)")
            }
            #endif
            try audit(app, name: "last-row-\(name)", extraIdentifiers: identifiers)
        }
    }

    // MARK: - Checks

    /// Launch Songs in the folded Duo window at `typeSize` and check the bottom field.
    ///
    /// - Parameters:
    ///   - typeSize: A `UIContentSizeCategory` raw value.
    ///   - name: Attachment suffix.
    /// - Returns: The empty field's frame and the rendered query's glyph height.
    @MainActor
    private func checkField(typeSize: String, name: String) throws -> (frame: CGRect, glyphHeight: CGFloat) {
        let app = try launchSongs(typeSize: typeSize)
        defer { app.terminate() }
        let window = app.windows.firstMatch.frame
        let fieldElement = app.descendants(matching: .any)[Self.fieldID]

        // Name, role and order, empty.
        let (entries, dump) = try walk(app, name: "songs-duo-filter-\(name)")
        let fields = entries.indices.filter { entries[$0].identifier == Self.fieldID }
        XCTAssertEqual(fields.count, 1, "Filter Songs fields\n\(dump)")
        let index = try XCTUnwrap(fields.first)
        let field = entries[index]
        XCTAssertEqual(field.elementType, .searchField, "role\n\(dump)")
        XCTAssertEqual(field.label, "Filter Songs", "name\n\(dump)")
        XCTAssertEqual(entries.filter { $0.elementType == .searchField }.count, 1,
                       "a second search field (the system drawer?)\n\(dump)")
        XCTAssertFalse(entries.contains { $0.identifier == Self.clearID }, "Clear shown while empty\n\(dump)")

        let promptPaint = RecognizedText.recognize(
            fieldElement, label: "Filter Songs", frame: field.frame
        )
        XCTAssertTrue(
            RecognizedText.showsWhole("Filter Songs", in: promptPaint.text),
            "Filter Songs placeholder did not fully paint at \(name): \(promptPaint.text ?? "none")"
        )
        #if FST_UIKIT_PORT
        let inlineActions = [("fst.songs.sort", "Sort"), ("fst.songs.filter", "Filter Songs")]
        var actionIndices: [Int] = []
        for (identifier, label) in inlineActions {
            let actions = entries.indices.filter { entries[$0].identifier == identifier }
            XCTAssertEqual(actions.count, 1, "\(label) buttons at \(name)\n\(dump)")
            let actionIndex = try XCTUnwrap(actions.first)
            let action = entries[actionIndex]
            XCTAssertEqual(action.elementType, .button, "\(label) role at \(name)\n\(dump)")
            XCTAssertEqual(action.label, label, "\(label) name at \(name)\n\(dump)")
            XCTAssertGreaterThanOrEqual(action.frame.width, 44, "\(label) width at \(name)")
            XCTAssertGreaterThanOrEqual(action.frame.height, 44, "\(label) height at \(name)")
            XCTAssertGreaterThan(actionIndex, index, "\(label) reads before Filter Songs\n\(dump)")
            XCTAssertEqual(action.frame.width, action.frame.height, accuracy: 0.5,
                           "\(label) is not circular at \(name): \(action.frame)")
            XCTAssertEqual(action.frame.height, fieldElement.frame.height, accuracy: 0.5,
                           "\(label) does not match the field height at \(name): \(action.frame) vs \(fieldElement.frame)")
            actionIndices.append(actionIndex)
        }
        XCTAssertEqual(actionIndices, actionIndices.sorted(), "Sort and Filter read out of order\n\(dump)")
        try assertActionGlyphsMatchMagnifier(
            in: app, field: fieldElement.frame, name: name
        )
        #endif

        // At the bottom, inside the window, read after the bar and the rows above it.
        let frame = field.frame
        XCTAssertGreaterThan(frame.midY, window.midY, "the field \(frame) is not in the bottom half of \(window)")
        XCTAssertLessThanOrEqual(frame.maxY, window.maxY + 0.5, "the field \(frame) leaves \(window)")
        XCTAssertGreaterThanOrEqual(frame.minX, window.minX - 0.5, "the field \(frame) leaves \(window)")
        XCTAssertLessThanOrEqual(frame.maxX, window.maxX + 0.5, "the field \(frame) leaves \(window)")
        let cover = window.size == CGSize(width: 466, height: 678)
        if cover, app.buttons["Settings"].firstMatch.frame.midX > window.midX {
            XCTAssertEqual(frame.minX, window.minX + 16, accuracy: 1,
                           "The empty field's target starts at the capsule margin, not after its magnifier")
        }
        if let bar = entries.firstIndex(where: { $0.elementType == .navigationBar }) {
            XCTAssertLessThan(bar, index, "the field reads before the navigation bar\n\(dump)")
        }
        let rowsAbove = entries.indices.filter { row in
            entries[row].elementType == .button && entries[row].identifier.hasPrefix("fst.songs.row.")
                && entries[row].frame.minY < frame.minY && entries[row].frame.maxY > window.minY
        }
        XCTAssertFalse(rowsAbove.isEmpty, "no song row drawn above the field\n\(dump)")
        XCTAssertTrue(rowsAbove.allSatisfy { $0 < index }, "the field reads before a row above it\n\(dump)")

        // Target: the field's element spans its capsule (at least 44 pt tall, hittable),
        // and a tap on the magnifier, the capsule's padding rather than the text, focuses it.
        XCTAssertGreaterThanOrEqual(frame.height, 44, "field \(frame)")
        XCTAssertTrue(fieldElement.isHittable, "the field is not hittable")
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.minX + 14, dy: frame.midY)).tap()
        let focused = FestivalApp.waitForKeyboardFocus(Self.fieldID, in: app, focused: true, timeout: FestivalApp.budget(5))
        XCTAssertTrue(focused, "a tap on the field's magnifier (\(frame.minX + 14), \(frame.midY)) did not focus it")

        // Editing: above the keyboard, Clear Search appears, named, 44 pt, and empties it.
        fieldElement.typeText(Self.query)
        let clear = app.buttons[Self.clearID]
        XCTAssertTrue(clear.waitForExistence(timeout: FestivalApp.budget(10)), "no Clear Search after typing")
        let keyboard = app.keyboards.firstMatch
        if keyboard.waitForExistence(timeout: FestivalApp.budget(5)) {
            XCTAssertLessThanOrEqual(fieldElement.frame.maxY, keyboard.frame.minY + 0.5,
                                     "the field \(fieldElement.frame) is under the keyboard \(keyboard.frame)")
        }
        let (typed, typedDump) = try walk(app, name: "songs-duo-filter-\(name)-typed")
        let clears = typed.indices.filter { typed[$0].identifier == Self.clearID }
        XCTAssertEqual(clears.count, 1, "Clear Search buttons\n\(typedDump)")
        let clearIndex = try XCTUnwrap(clears.first)
        let clearNode = typed[clearIndex]
        XCTAssertEqual(clearNode.elementType, .button, "Clear role\n\(typedDump)")
        XCTAssertEqual(clearNode.label, "Clear Search", "Clear name\n\(typedDump)")
        XCTAssertGreaterThanOrEqual(clearNode.frame.width, 44, "Clear Search \(clearNode.frame)")
        XCTAssertGreaterThanOrEqual(clearNode.frame.height, 44, "Clear Search \(clearNode.frame)")
        let typedField = try XCTUnwrap(typed.firstIndex { $0.identifier == Self.fieldID })
        XCTAssertGreaterThan(clearIndex, typedField, "Clear Search reads before the field\n\(typedDump)")
        #if FST_UIKIT_PORT
        XCTAssertLessThanOrEqual(typed[typedField].frame.intersection(clearNode.frame).width, 0.5,
                                 "The editable region must not cover the separate Clear Search button")
        #endif
        // VoiceOver skips unnamed containers; nothing named comes between. Images are
        // left out: the iOS snapshot also lists views marked `accessibilityHidden(true)`,
        // such as the decorative magnifier at AX5 (testing/apple/accessibility.md), and the
        // hosted `SongsBottomFilterFieldAccessibilityTests` prove the field exposes no image.
        let between = typed[(typedField + 1)..<max(clearIndex, typedField + 1)].filter { node in
            node.elementType != .image && (!node.label.isEmpty || !node.identifier.isEmpty)
        }
        let betweenDump = between.map { node in
            "\(node.elementType.rawValue) id='\(node.identifier)' label='\(node.label)' \(node.frame)"
        }.joined(separator: "\n")
        XCTAssertTrue(between.isEmpty, "between the field and Clear Search:\n\(betweenDump)")
        #if FST_UIKIT_PORT
        // R31: Clear Search belongs to the field, so Sort and Filter read after it, in
        // drawn order (field → Clear Search → Sort → Filter).
        let after = typed[(clearIndex + 1)...].filter { node in
            inlineActions.contains { $0.0 == node.identifier }
        }
        XCTAssertEqual(after.map(\.identifier), inlineActions.map(\.0),
                       "Expected Field → Clear Search → Sort → Filter\n\(typedDump)")
        for (first, second) in zip([clearNode] + after, after) {
            XCTAssertLessThanOrEqual(first.frame.maxX, second.frame.minX + 0.5,
                                     "\(first.label) \(first.frame) is not drawn before \(second.label) \(second.frame)")
        }
        for action in after {
            XCTAssertEqual(action.frame.width, action.frame.height, accuracy: 0.5,
                           "\(action.label) consumed a non-circular slot at AX5: \(action.frame)")
            XCTAssertEqual(action.frame.width, fieldElement.frame.height, accuracy: 0.5,
                           "\(action.label) is not sized to the field at AX5: \(action.frame)")
        }
        if typeSize == Self.ax5 {
            XCTAssertEqual(clearNode.frame.width, 44, accuracy: 0.5,
                           "Clear Search consumed editing width at AX5: \(clearNode.frame)")
        }
        #endif
        XCTAssertEqual(typed[typedField].value as? String, Self.query, "the field's value")
        XCTAssertTrue(clear.isHittable, "Clear Search is not hittable")

        let reading = RecognizedText.recognize(fieldElement, label: Self.query, frame: fieldElement.frame)
        if typeSize == Self.ax5, let painted = reading.text?
            .replacingOccurrences(of: " ", with: ""), !painted.isEmpty {
            XCTAssertTrue(Self.query.hasSuffix(painted),
                          "The scrolled AX5 field paints '\(painted)', not the caret-visible tail of '\(Self.query)'")
        } else {
            XCTAssertTrue(RecognizedText.showsWhole(Self.query, in: reading.text),
                          "The field paints '\(reading.text ?? "")', not '\(Self.query)'")
        }
        try audit(app, name: name)

        clear.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: clear)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: FestivalApp.budget(10)), .completed,
                       "Clear Search stayed after clearing")
        let value = (fieldElement.value as? String) ?? ""
        XCTAssertTrue(value.isEmpty || value == "Filter Songs", "the field kept '\(value)'")
        return (frame, try XCTUnwrap(reading.lineHeight))
    }

    /// The field magnifier and each icon-only action paint to the same visual height.
    @MainActor
    private func assertActionGlyphsMatchMagnifier(
        in app: XCUIApplication, field: CGRect, name: String
    ) throws {
        let window = app.windows.firstMatch.frame
        let screenshot = app.screenshot()
        let magnifier = try SongsUITestSupport.brightSymbolHeight(
            in: screenshot, window: window, control: field, centerX: field.minX + 20
        )
        for identifier in ["fst.songs.sort", "fst.songs.filter"] {
            let action = app.buttons[identifier]
            let symbol = try SongsUITestSupport.brightSymbolHeight(
                in: screenshot, window: window, control: action.frame,
                centerX: action.frame.midX
            )
            XCTAssertEqual(symbol, magnifier, accuracy: 1,
                           "\(identifier) glyph is \(symbol) pt vs magnifier \(magnifier) pt at \(name)")
            let attachment = XCTAttachment(screenshot: screenshot)
            attachment.name = "songs-duo-filter-glyphs-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    /// The scoped audit: field and Clear Search, plus any requested row or companion actions.
    @MainActor
    private func audit(_ app: XCUIApplication, name: String, extraIdentifiers: [String] = []) throws {
        let types: XCUIAccessibilityAuditType = [.hitRegion, .sufficientElementDescription, .dynamicType, .textClipped]
        var issues: [String] = []
        try SongsUITestSupport.performAuditRetryingTimeout(app, types, name: name, reset: { issues = [] }) { issue in
            guard let element = issue.element,
                  ([Self.fieldID, Self.clearID] + extraIdentifiers).contains(element.identifier) else { return true }
            if issue.auditType == .textClipped, element.identifier == Self.fieldID,
               issue.detailedDescription.contains("may be clipped at larger Dynamic Type sizes") {
                // The actual placeholder and typed query are checked in both Large and AX5.
                XCTContext.runActivity(named: issue.detailedDescription) { _ in }
                return true
            }
            issues.append("\(element.identifier): \(issue.compactDescription)\n\(issue.detailedDescription)")
            return true
        }
        XCTAssertTrue(issues.isEmpty, "audit \(name):\n\(issues.joined(separator: "\n"))")
    }

    // MARK: - Launch and walk

    /// All rendered song rows in the current hierarchy, including any extending under chrome.
    @MainActor
    private func allSongRows(in app: XCUIApplication) throws -> [XCUIElementSnapshot] {
        let nodes = try FestivalApp.snapshotNodes(in: app) { _ in true }
        return nodes.filter { $0.identifier.hasPrefix("fst.songs.row.") && $0.frame.width > 0 }
    }

    /// Whether two bottom-visible row snapshots reflect vertical scroll progress.
    private static func rowsMoved(from previous: XCUIElementSnapshot?, to current: XCUIElementSnapshot?) -> Bool {
        guard let previous, let current else { return previous?.identifier != current?.identifier }
        return previous.identifier != current.identifier || abs(previous.frame.maxY - current.frame.maxY) > 1
    }

    /// The bottom-most rendered song whose top is above the field, not an offscreen snapshot node.
    @MainActor
    private func bottomVisibleRow(in app: XCUIApplication, field: CGRect) throws -> XCUIElementSnapshot? {
        try visibleRows(in: app, field: field).max { $0.frame.minY < $1.frame.minY }
    }

    /// Rows intersecting the usable list area; the field itself is excluded.
    @MainActor
    private func visibleRows(in app: XCUIApplication, field: CGRect) throws -> [XCUIElementSnapshot] {
        let navBottom = app.navigationBars.firstMatch.frame.maxY
        return try allSongRows(in: app).filter {
            $0.frame.minY < field.minY && $0.frame.maxY > navBottom
        }
    }

    /// Launch Songs with no selected player on the folded Duo.
    ///
    /// - Parameter typeSize: A `UIContentSizeCategory` raw value.
    /// - Returns: The app, with the bottom field and the first rows on screen.
    /// - Throws: A skip without the Duo's vertical bar or when the fixture serves no rows.
    @MainActor
    private func launchSongs(typeSize: String) throws -> XCUIApplication {
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
        ])
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", typeSize,
            "-fst.songs.sortMode", "title", "-fst.songs.sortAscending", "YES",
        ]
        app.launch()
        guard isVerticalBar(app) else {
            app.terminate()
            throw XCTSkip("Needs the iPhone Duo vertical bar: ios_sim.py uitest --device duo --pose folded")
        }
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.songs.row.")).firstMatch
        guard row.waitForExistence(timeout: FestivalApp.budget(20)) else {
            app.terminate()
            throw XCTSkip("Songs showed no rows; run tools/mock_service.py on \(SongsUITestSupport.fixtureURL).")
        }
        XCTAssertTrue(app.descendants(matching: .any)[Self.fieldID].waitForExistence(timeout: FestivalApp.budget(10)),
                      "no bottom Filter Songs field on the folded Duo")
        return app
    }

    /// Whether the sections stand in a vertical bar (as `DuoSongTitleJourneyTests`).
    @MainActor
    private func isVerticalBar(_ app: XCUIApplication) -> Bool {
        func section(_ label: String) -> XCUIElement? {
            let matches = app.buttons.matching(NSPredicate(format: "label == %@", label))
            _ = matches.firstMatch.waitForExistence(timeout: FestivalApp.budget(15))
            return matches.allElementsBoundByIndex.first { $0.frame.width > 0 && $0.frame.height > 0 }
        }
        guard let songs = section("Songs"), let settings = section("Settings") else { return false }
        return abs(songs.frame.midX - settings.frame.midX) < 4
            && abs(songs.frame.midY - settings.frame.midY) > 20
    }

    /// The app's accessibility hierarchy in depth-first order (VoiceOver's order), with
    /// a dump attached for review.
    @MainActor
    private func walk(_ app: XCUIApplication, name: String) throws -> ([XCUIElementSnapshot], String) {
        let nodes = try FestivalApp.snapshotNodes(in: app) { _ in true }
        let dump = nodes.filter { node in
            ([.navigationBar, .button, .searchField, .textField] as [XCUIElement.ElementType]).contains(node.elementType)
                || node.identifier.hasPrefix("fst.songs.filter")
        }.map { "\($0.elementType.rawValue) id='\($0.identifier)' label='\($0.label)' \($0.frame)" }
            .joined(separator: "\n")
        let attachment = XCTAttachment(string: dump)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        return (nodes, dump)
    }
}
