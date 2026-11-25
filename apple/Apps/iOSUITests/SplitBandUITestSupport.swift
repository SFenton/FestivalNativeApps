import UIKit
import XCTest

// MARK: - Split band and root Back on device

/// Device checks for the on-demand split's band and its trailing pane's root Back (#344,
/// backfilled by #480; split-panes R1–R2), shared by the iPad bundle's
/// `IPadShellAccessibilityTests` and the iPhone bundle's
/// `DuoSplitBandAccessibilityJourneyTests` so iPad and iPhone Duo prove the same rules.
///
/// - The band gives VoiceOver nothing: no splitter, and the band node (XCUITest lists
///   SwiftUI views hidden with `accessibilityHidden`) is an unlabelled plain view.
/// - Root Back keeps a 44 × 44 pt hit region (HIG Buttons: "the hit region is at least 44x44
///   pt"; `.agents/testing/strategy.md`): XCUITest reports a system bar button's glass
///   (36 pt on iPadOS 26.5), not UIKit's hit region, so each tap lands off-centre inside a
///   44 pt square and must close the pane, as `NavButtonHitRegionJourneyTests` proves for
///   the shell's bar buttons. When the bar overflows, the system More button gets the same
///   taps and its menu must offer a named Back that closes the pane.
enum SplitBandUITestSupport {
    /// The semantic name and hit geometry of the trailing pane's root Back.
    struct RootBackLocation {
        let label: String
        let frame: CGRect
    }

    /// The band between the panes (`OnDemandSplitLayout`'s `SplitDivider`).
    static let bandID = "fst.split.divider"
    /// The trailing pane's container.
    static let paneID = "fst.split.trailing"
    /// The trailing pane's root Back (`fst.split.close` remains the stable automation ID).
    static let rootBackID = "fst.split.close"

    /// Offsets from a button's centre, all inside a 44 × 44 pt square
    /// (`NavButtonHitRegionJourneyTests.nearMisses`).
    static let nearMisses: [CGVector] = [
        CGVector(dx: -20, dy: 0), CGVector(dx: 20, dy: 0),
        CGVector(dx: 0, dy: -20), CGVector(dx: 0, dy: 20),
        CGVector(dx: -15, dy: -15), CGVector(dx: 15, dy: 15),
    ]

    /// Labels of the system bar's overflow button.
    static let overflowLabels = ["More", "Show More"]

    /// Tap a list row again to reopen its item beside the list, as `assertRootBackHitRegion`'s
    /// `reopen` does between near-miss taps.
    ///
    /// - Parameters:
    ///   - app: The app, with the split closed.
    ///   - rowID: The row's identifier.
    /// - Returns: Whether the trailing pane opened and settled.
    @MainActor
    static func reopen(_ app: XCUIApplication, row rowID: String,
                       file: StaticString = #filePath, line: UInt = #line) -> Bool {
        // The list widens back to full width after Back; wait until the row settles on
        // screen, read from retried snapshots rather than live `isHittable` polls (#703).
        var last: CGRect?, settled = false
        _ = try? FestivalApp.snapshot(of: app, within: FestivalApp.budget(5)) { root in
            let frame = FestivalApp.nodes(in: root) { $0.identifier == rowID && $0.elementType == .button }.first?.frame
            defer { last = frame }
            guard let frame, !frame.isEmpty, root.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return false }
            settled = frame == last
            return settled
        }
        guard let frame = last else {
            recordReopenFailure(app, rowID: rowID, reason: "no settled row snapshot exists after Back")
            XCTFail("reopen: no row \(rowID) after Back", file: file, line: line)
            return false
        }
        guard settled else {
            recordReopenFailure(app, rowID: rowID, reason: "row snapshot did not settle after Back")
            XCTFail("reopen: row \(rowID) \(frame) did not settle on screen after Back", file: file, line: line)
            return false
        }
        let row = app.buttons.matching(identifier: rowID).firstMatch
        guard row.exists, row.isHittable else {
            recordReopenFailure(app, rowID: rowID, reason: "settled snapshot row is not a live hittable button")
            XCTFail("reopen: row \(rowID) is not hittable after settling at \(frame)", file: file, line: line)
            return false
        }
        let scroller = app.scrollViews.containing(.button, identifier: rowID)
        guard scroller.count == 1, scroller.firstMatch.frame.intersects(row.frame) else {
            recordReopenFailure(app, rowID: rowID, reason: "live row has no visible owning scroller")
            XCTFail("reopen: row \(rowID) has no visible owning scroller", file: file, line: line)
            return false
        }
        // On the physical Duo, XCTest's app origin and snapshot frames can use the
        // display's opposite axes. Resolve the tap from the live semantic button.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        guard waitForPane(app, open: true), trailingPane(app) != nil else {
            recordReopenFailure(app, rowID: rowID, reason: "live row tap did not reopen its pane")
            XCTFail("reopen: row \(rowID) did not reopen its item", file: file, line: line)
            return false
        }
        guard row.isSelected else {
            recordReopenFailure(app, rowID: rowID, reason: "reopened pane did not preserve row selection")
            XCTFail("reopen: row \(rowID) did not retain selection", file: file, line: line)
            return false
        }
        return true
    }

    /// Captures the live semantic target and its hierarchy when a repeated reopen fails.
    @MainActor
    private static func recordReopenFailure(
        _ app: XCUIApplication, rowID: String, reason: String
    ) {
        XCTContext.runActivity(named: "split reopen failed: \(rowID)") { activity in
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "split-reopen-failure-\(rowID)-inner-display"
            screenshot.lifetime = .keepAlways
            activity.add(screenshot)
            let hierarchy = XCTAttachment(string: "\(reason)\nwindow=\(app.windows.firstMatch.frame)\n"
                + app.debugDescription)
            hierarchy.name = "split-reopen-failure-\(rowID)-hierarchy"
            hierarchy.lifetime = .keepAlways
            activity.add(hierarchy)
        }
    }

    /// The first element with an identifier, of any type.
    @MainActor
    static func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Compete keeps the hub mounted while each View All route opens in its trailing stack.
    /// One Back from a player profile or Rival Detail restores that board; root Back closes it.
    ///
    /// - Parameters:
    ///   - app: A loaded Compete hub.
    ///   - checkLeadingPane: Optional measurement of the hub immediately after Full Rankings opens.
    ///   - nestedBack: Resolves the native Back for a depth-pushed page. iPad resolves
    ///     it from the trailing navigation bar; physical Duo resolves the system
    ///     `BackButton` without using application-origin coordinates.
    @MainActor
    static func assertCompeteViewAllKeepsHubAndNestedRivals(
        in app: XCUIApplication,
        checkLeadingPane: ((CGRect) throws -> Void)? = nil,
        nestedBack: (CGRect) throws -> XCUIElement?
    ) throws {
        let hub = app.navigationBars["Compete"]
        let trailing = element(app, paneID)
        let rootBack = app.buttons[rootBackID]

        func assertInTrailingPane(_ content: XCUIElement, line: UInt = #line) {
            let frame = content.frame
            let pane = trailing.frame
            XCTAssertFalse(frame.isEmpty, "\(content.identifier) must be measurable", line: line)
            let location = "\(content.identifier) is outside \(pane): \(frame)"
            XCTAssertGreaterThanOrEqual(frame.minX, pane.minX - 1, location, line: line)
            XCTAssertTrue(pane.contains(CGPoint(x: frame.midX, y: frame.midY)), location, line: line)
        }

        let rankingsAction = app.buttons["fst.compete.leaderboard-card.Solo_Guitar.view-all"]
        XCTAssertTrue(rankingsAction.waitForExistence(timeout: 20))
        SongsUITestSupport.reveal(rankingsAction, in: app, scrollingUp: true)
        rankingsAction.tap()

        XCTAssertTrue(waitForPane(app, open: true), "Full Rankings opens beside Compete")
        let rankings = element(app, "fst.full-rankings.ranked-count")
        XCTAssertTrue(rankings.waitForExistence(timeout: 15), "Full Rankings loads in the trailing pane")
        assertInTrailingPane(rankings)
        XCTAssertTrue(hub.exists, "Compete stays mounted beside Full Rankings")
        try checkLeadingPane?(trailing.frame)
        XCTAssertTrue(rootBack.waitForExistence(timeout: 5), "Full Rankings has root Back")
        let originalRankingsFrame = rankings.frame
        let playerRows = app.buttons.matching(identifier: "fst.rankings.row.fixture-player-1")
        let rankedPlayer = try XCTUnwrap(playerRows.allElementsBoundByIndex.first {
            $0.isHittable && trailing.frame.contains($0.frame)
        }, "Open the ranked player from the trailing board, not the hub's preview")
        XCTAssertTrue(rankedPlayer.label.contains("Fixture Player 1"))
        rankedPlayer.tap()
        let player = element(app, "fst.player.available")
        XCTAssertTrue(player.waitForExistence(timeout: 15))
        SongsUITestSupport.assertPlayerTitle("Fixture Player 1", in: app)
        XCTAssertTrue(rootBack.waitForNonExistence(timeout: 5), "The pushed Profile owns depth Back")
        let profileBack = try XCTUnwrap(try nestedBack(trailing.frame), "Profile has native depth Back")
        SongsUITestSupport.record(app, name: "compete-rankings-profile")
        profileBack.tap()
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) {
            !player.exists && rankings.isHittable && rootBack.isHittable
        }, "Back must restore the same Full Rankings pane, with its own Back still reachable")
        assertInTrailingPane(rankings)
        XCTAssertEqual(rankings.frame.minX, originalRankingsFrame.minX, accuracy: 1)
        XCTAssertEqual(rankings.frame.minY, originalRankingsFrame.minY, accuracy: 1)
        SongsUITestSupport.record(app, name: "compete-restored-rankings")
        rootBack.tap()
        XCTAssertTrue(waitForPane(app, open: false), "Back closes Full Rankings")

        let quickLinks = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(quickLinks.waitForExistence(timeout: 10))
        quickLinks.tap()
        let rivals = FestivalApp.quickLinkRow("rivals", label: "Rivals", in: app)
        XCTAssertTrue(rivals.waitForExistence(timeout: 5))
        rivals.tap()
        let rivalsAction = app.buttons["fst.rivals.song.Solo_Guitar.view-all"]
        XCTAssertTrue(rivalsAction.waitForExistence(timeout: 15))
        SongsUITestSupport.reveal(rivalsAction, in: app, scrollingUp: true)
        rivalsAction.tap()

        XCTAssertTrue(waitForPane(app, open: true), "All Rivals opens beside Compete")
        let rows = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'fst.all-rivals.row.'"
        ))
        let rival = rows.firstMatch
        XCTAssertTrue(rival.waitForExistence(timeout: 15), "All Rivals loads in the trailing pane")
        XCTAssertTrue(rival.isHittable)
        assertInTrailingPane(rival)
        rival.tap()

        let detail = element(app, "fst.rival-detail.title")
        XCTAssertTrue(detail.waitForExistence(timeout: 15), "Rival Detail pushes in the All Rivals stack")
        assertInTrailingPane(detail)
        // UIKit can promote this action from the pane's toolbar into the display-edge rail.
        let profile = element(app, "fst.rival-detail.view-profile")
        XCTAssertTrue(profile.waitForExistence(timeout: 15), "Rival Detail exposes View Profile")
        XCTAssertTrue(hub.exists, "Compete stays mounted beside Rival Detail")
        XCTAssertTrue(rootBack.waitForNonExistence(timeout: 5), "Rival Detail replaces the pane's root Back")

        let back = try XCTUnwrap(try nestedBack(trailing.frame), "Rival Detail has native depth Back")
        back.tap()
        XCTAssertTrue(rival.waitForExistence(timeout: 10), "The first Back returns to All Rivals")
        XCTAssertTrue(trailing.exists, "All Rivals remains in the trailing pane")
        assertInTrailingPane(rival)
        XCTAssertTrue(rootBack.waitForExistence(timeout: 5), "All Rivals restores root Back")
        rootBack.tap()
        XCTAssertTrue(waitForPane(app, open: false), "The second Back closes All Rivals")
        XCTAssertTrue(hub.exists, "Compete remains mounted after the trailing stack closes")
    }

    /// The trailing pane's frame, or nil while the split is closed.
    ///
    /// Read from a retried snapshot (``FestivalApp/currentSnapshot(of:retryFor:)``), not a
    /// live `exists`: polling the pane after Close stalled past XCTest's retries on the CI
    /// runner (#703). Only when every snapshot fails is the live query asked.
    @MainActor
    static func trailingPane(_ app: XCUIApplication) -> CGRect? {
        if let root = FestivalApp.currentSnapshot(of: app) { return trailingPane(in: root) }
        let pane = element(app, paneID)
        return pane.exists ? pane.frame : nil
    }

    /// The trailing pane's frame in one snapshot, or nil while the split is closed.
    ///
    /// - Parameters:
    ///   - root: The app's snapshot.
    ///   - navigationBarFallback: When the pane's container is not listed (iOS 27.1 on
    ///     iPhone Duo does not expose `fst.split.trailing`), take the navigation bar that
    ///     starts right of the window's middle, in its top half, as the pane's leading edge.
    /// - Returns: The pane's frame, or nil.
    @MainActor
    static func trailingPane(in root: XCUIElementSnapshot, navigationBarFallback: Bool = false) -> CGRect? {
        if let pane = FestivalApp.node(paneID, in: root) { return pane.frame }
        guard navigationBarFallback else { return nil }
        let window = FestivalApp.nodes(in: root) { $0.elementType == .window }.first?.frame ?? root.frame
        let bars = FestivalApp.nodes(in: root) { $0.elementType == .navigationBar }.map(\.frame)
            .filter { $0.height > 0 && $0.minX > window.midX - 40 && $0.maxY < window.midY }
        guard let bar = bars.first else { return nil }
        return CGRect(x: bar.minX, y: window.minY, width: window.maxX - bar.minX, height: window.height)
    }

    /// Wait for the trailing pane's root Back button to be on screen in the bar, read from
    /// retried snapshots rather than a live `waitForExistence` and `isHittable` (#703).
    ///
    /// - Parameters:
    ///   - app: The app.
    ///   - timeout: Budget on a physical Mac (``FestivalApp/budget(_:inVirtualMachine:)``).
    /// - Returns: Back's node once its frame is on screen, or nil when it is not in the bar
    ///   (it overflowed into More) or every snapshot failed.
    @MainActor
    static func waitForRootBack(_ app: XCUIApplication, timeout: TimeInterval) -> RootBackLocation? {
        func rootBack(_ root: XCUIElementSnapshot) -> XCUIElementSnapshot? {
            FestivalApp.nodes(in: root) {
                $0.identifier == rootBackID && $0.elementType == .button && !$0.frame.isEmpty
                    && root.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY))
            }.first
        }
        if let root = try? FestivalApp.snapshot(
            of: app, within: FestivalApp.budget(timeout), until: { rootBack($0) != nil }
        ), let node = rootBack(root) {
            return RootBackLocation(label: node.label, frame: node.frame)
        }
        let live = app.buttons.matching(identifier: rootBackID).firstMatch
        guard live.waitForExistence(timeout: 1), live.isHittable else { return nil }
        let frame = live.frame
        guard !frame.isEmpty else { return nil }
        return RootBackLocation(label: live.label, frame: frame)
    }

    /// Wait until the trailing pane is open (and stops sliding in) or closed.
    ///
    /// - Parameters:
    ///   - app: The app.
    ///   - open: Whether to wait for the pane to be open.
    ///   - timeout: Budget on a physical Mac (``FestivalApp/budget(_:inVirtualMachine:)``).
    /// - Returns: Whether the pane reached that state.
    @MainActor
    @discardableResult
    static func waitForPane(_ app: XCUIApplication, open: Bool, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date.now.addingTimeInterval(FestivalApp.budget(timeout))
        var last: CGRect?
        repeat {
            let frame = trailingPane(app)
            if open, let frame, let last, abs(frame.minX - last.minX) < 0.5 { return true }
            if !open, frame == nil { return true }
            last = frame
            Thread.sleep(forTimeInterval: 0.3)
        } while Date.now < deadline
        return open ? last != nil : trailingPane(app) == nil
    }

    /// Samples the installed pane's frame while a pose/layout transition runs.
    ///
    /// - Parameters:
    ///   - app: The running app.
    ///   - duration: Sampling window.
    ///   - interval: Minimum delay between XCUITest snapshots.
    /// - Returns: Time-stamped pane frames, omitting duplicate frames.
    @MainActor
    static func samplePaneTransition(
        _ app: XCUIApplication, duration: TimeInterval = 0.8, interval: TimeInterval = 0.025
    ) -> [(elapsed: TimeInterval, frame: CGRect)] {
        let start = Date.now
        let deadline = start.addingTimeInterval(duration)
        var samples: [(elapsed: TimeInterval, frame: CGRect)] = []
        repeat {
            if let frame = trailingPane(app), frame != samples.last?.frame {
                samples.append((Date.now.timeIntervalSince(start), frame))
            }
            Thread.sleep(forTimeInterval: interval)
        } while Date.now < deadline
        return samples
    }

    /// The band gives VoiceOver nothing to announce: no splitter anywhere, and the band,
    /// if XCUITest lists it, is an unlabelled plain node.
    ///
    /// - Parameters:
    ///   - nodes: One snapshot's nodes, depth first.
    ///   - context: Failure message prefix.
    @MainActor
    static func assertBandIsSilent(
        _ nodes: [XCUIElementSnapshot], _ context: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let splitters = nodes.filter { $0.elementType == .splitter || $0.elementType == .splitGroup }
        XCTAssertTrue(splitters.isEmpty, "\(context): no splitter for VoiceOver to announce: "
                      + "\(splitters.map(\.identifier))", file: file, line: line)
        for band in nodes where band.identifier == bandID {
            XCTAssertEqual(band.elementType, .other, "\(context): the band is a plain view", file: file, line: line)
            XCTAssertTrue(band.label.isEmpty && (band.value as? String ?? "").isEmpty,
                          "\(context): the band has nothing to read ('\(band.label)')", file: file, line: line)
        }
    }

    /// The overflow button of the trailing pane's bar, when root Back is not in the bar.
    @MainActor
    static func overflowButton(_ app: XCUIApplication, pane: CGRect) -> XCUIElement? {
        let candidates = app.buttons.matching(NSPredicate(
            format: "label IN %@ OR identifier == %@",
            overflowLabels, "BottomOverflowBarButtonItem"
        ))
        for index in 0..<candidates.count {
            let button = candidates.element(boundBy: index)
            if button.exists, button.isHittable, pane.contains(CGPoint(x: button.frame.midX, y: button.frame.midY)) {
                return button
            }
        }
        return nil
    }

    /// Root Back's (or, when the bar overflows, the More button's) 44 pt hit region and name,
    /// on an open split.
    ///
    /// In the bar, Back must be named "Back" and every near-miss tap must close the pane;
    /// `reopen` opens the same item again between taps. In the overflow menu, every
    /// near-miss tap on More must open a menu whose named Back item is at least 44 pt
    /// tall; the last one is chosen and must close the pane. Ends with the pane closed.
    ///
    /// - Parameters:
    ///   - app: The app, with the trailing pane open.
    ///   - context: Failure message prefix.
    ///   - reopen: Opens the same item again (``reopen(_:row:file:line:)``); returns whether
    ///     the pane opened, failing with its reason when not.
    /// - Returns: Whether Back was in the bar (false: it overflowed into More).
    @MainActor
    @discardableResult
    static func assertRootBackHitRegion(
        _ app: XCUIApplication, _ context: String, reopen: () -> Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) -> Bool {
        guard let pane = trailingPane(app) else {
            XCTFail("\(context): no trailing pane to close", file: file, line: line)
            return false
        }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        if var rootBack = waitForRootBack(app, timeout: 3) {
            XCTAssertEqual(rootBack.label, "Back", "\(context): the pane root is named Back", file: file, line: line)
            XCTAssertTrue(pane.contains(CGPoint(x: rootBack.frame.midX, y: rootBack.frame.midY)),
                          "\(context): Back \(rootBack.frame) is in the trailing pane \(pane)", file: file, line: line)
            for (index, offset) in nearMisses.enumerated() {
                let frame = rootBack.frame
                if UIDevice.current.userInterfaceIdiom == .phone {
                    // The Duo rail can live outside the application's coordinate space.
                    app.buttons[rootBackID].firstMatch
                        .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(offset).tap()
                } else {
                    origin.withOffset(CGVector(dx: frame.midX + offset.dx, dy: frame.midY + offset.dy)).tap()
                }
                guard waitForPane(app, open: false, timeout: 5) else {
                    XCTFail("\(context): Back \(frame) ignored a tap at (\(Int(offset.dx)), \(Int(offset.dy))) pt "
                            + "from its centre inside the 44 pt target", file: file, line: line)
                    return true
                }
                if index < nearMisses.count - 1 {
                    guard reopen() else { return true }
                    guard waitForRootBack(app, timeout: 5) != nil else {
                        XCTFail("\(context): the reopened pane has no Back", file: file, line: line)
                        return true
                    }
                    // A tap during the slide-in can land on the moving bar; read Back once
                    // the bar has settled.
                    RunLoop.current.run(until: Date().addingTimeInterval(FestivalApp.budget(0.6)))
                    guard let settled = waitForRootBack(app, timeout: 5) else {
                        XCTFail("\(context): the reopened pane's Back is not on screen", file: file, line: line)
                        return true
                    }
                    rootBack = settled
                }
            }
            return true
        }
        guard let more = overflowButton(app, pane: pane) else {
            XCTFail("\(context): the trailing pane's Back is neither in its bar nor in its More menu",
                    file: file, line: line)
            return false
        }
        let item = app.buttons.matching(NSPredicate(
            format: "label == 'Back' AND identifier != %@", "fst.split.list-back"
        )).firstMatch
        for offset in nearMisses {
            let frame = more.frame
            origin.withOffset(CGVector(dx: frame.midX + offset.dx, dy: frame.midY + offset.dy)).tap()
            guard item.waitForExistence(timeout: FestivalApp.budget(3)) else {
                XCTFail("\(context): More \(frame) ignored a tap at (\(Int(offset.dx)), \(Int(offset.dy))) pt "
                        + "from its centre, or its menu has no Back", file: file, line: line)
                return false
            }
            XCTAssertGreaterThanOrEqual(item.frame.height, 44, "\(context): the Back menu item \(item.frame)",
                                        file: file, line: line)
            if offset != nearMisses.last {
                // Dismiss the menu without choosing (a tap on the dimmed leading pane).
                origin.withOffset(CGVector(dx: pane.minX / 2, dy: app.windows.firstMatch.frame.midY)).tap()
                let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: item)
                _ = XCTWaiter.wait(for: [gone], timeout: FestivalApp.budget(3))
                XCTAssertNotNil(trailingPane(app), "\(context): dismissing More kept the pane", file: file, line: line)
            }
        }
        item.tap()
        XCTAssertTrue(waitForPane(app, open: false), "\(context): More › Back closes the pane", file: file, line: line)
        return false
    }
}
