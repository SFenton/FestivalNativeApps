import Darwin
import XCTest

/// An opt-in physical-device runner that records three bounded drags while attached
/// to an already-running FST Suggestions list.
final class LiveSuggestionsGestureTests: XCTestCase {
    private static let optIn = "FST_LIVE_SUGGESTIONS_GESTURES"
    private static let applicationBundleIdentifier = "com.sfenton.festivalscoretracker.native"
    private static let listIdentifier = "fst.suggestions.list"
    private static let rowIdentifierPrefix = "fst.suggestions.row."
    private static let minimumMovement: CGFloat = 8

    /// Open the existing player's native tab once, outside the measured gesture run.
    @MainActor
    func testOpenExistingSuggestionsTab() throws {
        guard ProcessInfo.processInfo.environment["FST_LIVE_SUGGESTIONS_OPEN_TAB"] == "1" else {
            throw XCTSkip("Explicit tab navigation opt-in is required.")
        }
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: Self.applicationBundleIdentifier)
        try requireOrReactivateRunning(app)
        try openExistingSuggestionsTab(in: app)
    }

    /// Resolve only the normal tab for the current identity; never select a player or retry a read.
    @MainActor
    private func openExistingSuggestionsTab(in app: XCUIApplication) throws {
        let dismiss = app.buttons["fst.whats-new.dismiss"]
        if dismiss.exists && dismiss.isHittable { dismiss.tap() }

        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", Self.rowIdentifierPrefix))
        if !rows.firstMatch.exists || !rows.firstMatch.isHittable {
            let tabs = app.tabBars.buttons
            let suggestions = tabs.matching(identifier: "Suggestions")
            guard suggestions.firstMatch.waitForExistence(timeout: 5), suggestions.count == 1,
                  suggestions.firstMatch.isHittable else {
                if tabs["Songs"].exists && tabs["Leaderboards"].exists && tabs["Settings"].exists
                    && !tabs["Compete"].exists && !suggestions.firstMatch.exists {
                    XCTFail("FST_SETUP_NO_SELECTED_PROFILE")
                } else if app.buttons["fst.first-run.skip"].exists {
                    XCTFail("FST_SETUP_FIRST_RUN")
                } else {
                    XCTFail("FST_SETUP_TAB_UNAVAILABLE")
                }
                throw LiveRunnerStop.page
            }
            if !suggestions.firstMatch.isSelected { suggestions.firstMatch.tap() }
        }
        guard rows.firstMatch.waitForExistence(timeout: 25) else {
            let nodes = app.descendants(matching: .any)
            if nodes["fst.suggestions.empty"].exists { XCTFail("FST_SETUP_NO_SELECTED_PROFILE") }
            else if nodes["fst.suggestions.no-results"].exists { XCTFail("FST_SETUP_NO_RESULTS") }
            else if nodes["fst.suggestions.syncing"].exists { XCTFail("FST_SETUP_SYNCING") }
            else { XCTFail("FST_SETUP_ROWS_UNAVAILABLE") }
            throw LiveRunnerStop.page
        }
        _ = try requirePopulatedVisibleSuggestions(in: app)
    }

    /// Runs exactly three drags: up, continued up, then down.
    ///
    /// The app must already be running in the foreground or background on a populated
    /// Suggestions page. A stopped app is never activated, launched or installed.
    ///
    /// - Throws: `LiveRunnerStop` when the runner is not explicitly opted in or the
    ///   current AX state cannot prove the required native page and movement.
    @MainActor
    func testLiveSuggestionsThreeNativeDrags() throws {
        guard ProcessInfo.processInfo.environment[Self.optIn] == "1" else {
            throw XCTSkip("Runner opt-in is required.")
        }
        continueAfterFailure = false

        let app = XCUIApplication(bundleIdentifier: Self.applicationBundleIdentifier)
        if ProcessInfo.processInfo.environment["FST_LIVE_SUGGESTIONS_WAIT_FOR_TRACED_LAUNCH"] == "1" {
            guard app.wait(for: .runningForeground, timeout: 45) else {
                XCTFail("FST_TRACE_LAUNCH_NOT_FOREGROUND")
                throw LiveRunnerStop.appState
            }
            try openExistingSuggestionsTab(in: app)
        } else {
            try requireOrReactivateRunning(app)
        }

        let directions: [(startY: CGFloat, endY: CGFloat, expectedDelta: CGFloat)] = [
            (0.76, 0.34, -1),
            (0.76, 0.34, -1),
            (0.34, 0.76, 1),
        ]
        var gestures: [GestureEvidence] = []
        for direction in directions {
            let (list, beforeRows) = try requirePopulatedVisibleSuggestions(in: app)
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: direction.startY))
            let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: direction.endY))

            let conditions = ProcessInfo.processInfo
            let thermal = conditions.thermalState.rawValue
            let lowPower = conditions.isLowPowerModeEnabled
            let startMach = mach_absolute_time()
            start.press(
                forDuration: 0.05,
                thenDragTo: end,
                withVelocity: .slow,
                thenHoldForDuration: 0.15
            )
            let endMach = mach_absolute_time()

            let (_, afterRows) = try requirePopulatedVisibleSuggestions(in: app)
            let moved = contentMoved(before: beforeRows, after: afterRows, direction: direction.expectedDelta)
            guard moved else {
                XCTFail("Suggestions content movement could not be verified.")
                throw LiveRunnerStop.movement
            }
            gestures.append(
                GestureEvidence(
                    index: gestures.count + 1,
                    startMach: startMach,
                    endMach: endMach,
                    moved: true,
                    thermal: thermal,
                    lowPower: lowPower
                )
            )
        }

        XCTAssertEqual(gestures.count, 3)
        attach(gestures)
    }

    // MARK: - App State

    /// Requires an already-running app and only foregrounds an existing background process.
    ///
    /// - Parameter app: The FST automation proxy.
    /// - Throws: `LiveRunnerStop.appState` for a stopped or unrecognized process.
    @MainActor
    private func requireOrReactivateRunning(_ app: XCUIApplication) throws {
        switch app.state {
        case .runningForeground:
            break
        case .runningBackground, .runningBackgroundSuspended:
            app.activate()
            guard app.wait(for: .runningForeground, timeout: 5) else {
                XCTFail("The running app could not be moved to the foreground.")
                throw LiveRunnerStop.appState
            }
        case .unknown, .notRunning:
            XCTFail("The app must already be running.")
            throw LiveRunnerStop.appState
        @unknown default:
            XCTFail("The app is in an unsupported process state.")
            throw LiveRunnerStop.appState
        }
    }

    // MARK: - Accessibility Evidence

    /// Requires a hittable native collection and populated visible native row buttons.
    ///
    /// - Parameter app: The FST automation proxy.
    /// - Returns: The Suggestions list and anonymous frame/identity evidence for its visible rows.
    /// - Throws: `LiveRunnerStop.page` when the wrong page, an empty list or hidden rows are present.
    @MainActor
    private func requirePopulatedVisibleSuggestions(
        in app: XCUIApplication
    ) throws -> (XCUIElement, [RowEvidence]) {
        let nativeList = app.collectionViews[Self.listIdentifier]
        let list = nativeList.exists ? nativeList : app.scrollViews[Self.listIdentifier]
        guard list.waitForExistence(timeout: 3), list.isHittable else {
            XCTFail("A visible native Suggestions list is required.")
            throw LiveRunnerStop.page
        }

        let rows = list.descendants(matching: .button).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", Self.rowIdentifierPrefix)
        )
        let listFrame = list.frame
        var evidence: [RowEvidence] = []
        for index in 0..<min(rows.count, 128) {
            let row = rows.element(boundBy: index)
            guard row.exists, row.isHittable else { continue }
            let frame = row.frame
            guard !frame.isNull, !frame.isEmpty, frame.intersects(listFrame) else { continue }
            let identity = row.identifier
            guard !identity.isEmpty else { continue }
            evidence.append(RowEvidence(identity: identity, frame: frame))
        }

        guard !evidence.isEmpty else {
            XCTFail("A visible Suggestions row hit is required.")
            throw LiveRunnerStop.page
        }
        return (list, evidence)
    }

    /// Compares on-device row identities and frames without exporting either.
    ///
    /// - Parameters:
    ///   - before: Visible rows before the gesture.
    ///   - after: Visible rows after the gesture.
    ///   - direction: `-1` for content moving up and `1` for content moving down.
    /// - Returns: Whether at least one matching row moved far enough in the expected direction.
    @MainActor
    private func contentMoved(
        before: [RowEvidence],
        after: [RowEvidence],
        direction: CGFloat
    ) -> Bool {
        before.contains { prior in
            after.contains { current in
                guard current.identity == prior.identity else { return false }
                let delta = (current.frame.midY - prior.frame.midY) * direction
                return delta >= Self.minimumMovement
            }
        }
    }

    // MARK: - Attachment

    /// Adds the runner-only fixed-shape JSON evidence attachment.
    ///
    /// - Parameter gestures: Exactly three completed gesture records.
    @MainActor
    private func attach(_ gestures: [GestureEvidence]) {
        let entries = gestures.map {
            "{\"index\":\($0.index),\"start_mach\":\($0.startMach),\"end_mach\":\($0.endMach),\"moved\":\($0.moved)}"
        }
        let conditions = gestures.map { "{\"thermal\":\($0.thermal),\"low_power\":\($0.lowPower)}" }
        let json = "{\"version\":1,\"gestures\":[\(entries.joined(separator: ","))],\"conditions\":[\(conditions.joined(separator: ","))]}"
        let attachment = XCTAttachment(data: Data(json.utf8), uniformTypeIdentifier: "public.json")
        attachment.name = "live-suggestions-gestures"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

// MARK: - Runner-Only Evidence

private struct RowEvidence {
    let identity: String
    let frame: CGRect
}

private struct GestureEvidence {
    let index: Int
    let startMach: UInt64
    let endMach: UInt64
    let moved: Bool
    let thermal: Int
    let lowPower: Bool
}

private enum LiveRunnerStop: Error {
    case appState
    case page
    case movement
}
