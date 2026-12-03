import Darwin
import XCTest

/// An opt-in physical-device runner for bounded drags and native flicks on an FST page.
final class LiveSuggestionsGestureTests: XCTestCase {
    private static let optIn = "FST_LIVE_SUGGESTIONS_GESTURES"
    private static let openPageOptIn = "FST_LIVE_SUGGESTIONS_OPEN_PAGE"
    private static let flickOptIn = "FST_LIVE_PAGE_FLICKS"
    private static let applicationBundleIdentifier = "com.sfenton.festivalscoretracker.native"
    private static let listIdentifier = "fst.suggestions.list"
    private static let rowIdentifierPrefix = "fst.suggestions.row."
    private static let categoryIdentifierPrefix = "fst.suggestions.category."
    private static let minimumMovement: CGFloat = 8
    private static let minimumFlickMovement: CGFloat = 48
    private static let minimumMeaningfulContactSeconds: CGFloat = 0.45
    private static let sustainedVelocity: CGFloat = 125
    private static let minimumSustainedSeconds: CGFloat = 4.75
    private static let defaultFlickVelocity: CGFloat = 700
    private static let defaultFlickPattern = "forward,forward,forward,reverse"
    private static let pageContracts = [
        PageContract(
            page: "suggestions",
            tab: "Suggestions",
            listIdentifier: "fst.suggestions.list",
            rowIdentifierPrefix: "fst.suggestions.row.",
            stableIdentifierPrefix: "fst.suggestions.category."
        ),
    ]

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

    /// Open one registered native tab once, outside a measured flick run.
    @MainActor
    func testOpenNamedPage() throws {
        guard ProcessInfo.processInfo.environment[Self.openPageOptIn] == "1" else {
            throw XCTSkip("Explicit page navigation opt-in is required.")
        }
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: Self.applicationBundleIdentifier)
        try requireOrReactivateRunning(app)
        try openNamedPage(try configuredPageContract(), in: app)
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

    /// Opens a registered tab by fixed contract. Add future pages here without changing the measurement method.
    @MainActor
    private func openNamedPage(_ page: PageContract, in app: XCUIApplication) throws {
        if page.page == "suggestions" {
            try openExistingSuggestionsTab(in: app)
            return
        }

        let dismiss = app.buttons["fst.whats-new.dismiss"]
        if dismiss.exists && dismiss.isHittable { dismiss.tap() }
        let rows = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", page.rowIdentifierPrefix)
        )
        if !rows.firstMatch.exists || !rows.firstMatch.isHittable {
            let tab = app.tabBars.buttons.matching(identifier: page.tab)
            guard tab.firstMatch.waitForExistence(timeout: 5), tab.count == 1,
                  tab.firstMatch.isHittable else {
                XCTFail("FST_SETUP_TAB_UNAVAILABLE")
                throw LiveRunnerStop.page
            }
            if !tab.firstMatch.isSelected { tab.firstMatch.tap() }
        }
        guard rows.firstMatch.waitForExistence(timeout: 25) else {
            XCTFail("FST_SETUP_PAGE_ROWS_UNAVAILABLE")
            throw LiveRunnerStop.page
        }
        _ = try requirePopulatedVisiblePage(page, in: app)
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

        let sustained = ProcessInfo.processInfo.environment["FST_LIVE_SUGGESTIONS_SUSTAINED"] == "1"
        let low: CGFloat = sustained ? 0.07 : 0.34
        let high: CGFloat = sustained ? 0.82 : 0.76
        let directions: [(startY: CGFloat, endY: CGFloat, expectedDelta: CGFloat)] = [
            (high, low, -1), (high, low, -1), (low, high, 1),
        ]
        var gestures: [GestureEvidence] = []
        for direction in directions {
            let (list, beforeRows) = try requirePopulatedVisibleSuggestions(in: app)
            let beforeAnchors = sustained ? try stableAnchors(in: list) : []
            if sustained && list.frame.height * (high - low) / Self.sustainedVelocity < Self.minimumSustainedSeconds {
                XCTFail("Sustained gesture has insufficient nominal moving duration.")
                throw LiveRunnerStop.movement
            }
            let x: CGFloat = sustained ? 0.02 : 0.72
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: x, dy: direction.startY))
            let end = list.coordinate(withNormalizedOffset: CGVector(dx: x, dy: direction.endY))

            let conditions = ProcessInfo.processInfo
            let thermal = conditions.thermalState.rawValue
            let lowPower = conditions.isLowPowerModeEnabled
            let startMach = mach_absolute_time()
            start.press(
                forDuration: 0.05,
                thenDragTo: end,
                withVelocity: sustained ? XCUIGestureVelocity(rawValue: Self.sustainedVelocity) : .slow,
                thenHoldForDuration: sustained ? 0 : 0.15
            )
            let endMach = mach_absolute_time()

            let (_, afterRows) = try requirePopulatedVisibleSuggestions(in: app)
            let afterAnchors = sustained ? try stableAnchors(in: list) : []
            let moved = sustained
                ? anchorMoved(before: beforeAnchors, after: afterAnchors, direction: direction.expectedDelta)
                : contentMoved(before: beforeRows, after: afterRows, direction: direction.expectedDelta)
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

    /// Runs a variable-length high-velocity sequence on an already-open registered page.
    @MainActor
    func testLivePageNativeFlicks() throws {
        guard ProcessInfo.processInfo.environment[Self.flickOptIn] == "1" else {
            throw XCTSkip("Native flick runner opt-in is required.")
        }
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: Self.applicationBundleIdentifier)
        try requireOrReactivateRunning(app)

        let page = try configuredPageContract()
        let plan = try configuredGesturePlan()
        var gestures: [FlickGestureEvidence] = []
        for step in plan.gestures {
            let direction = step.direction
            let (list, _) = try requirePopulatedVisiblePage(page, in: app)
            let before = try stableAnchors(in: list, page: page)
            let startY = step.startY
            let endY = step.endY
            guard list.frame.height * abs(startY - endY) >= Self.minimumFlickMovement else {
                XCTFail("Fast flick has insufficient nominal distance.")
                throw LiveRunnerStop.movement
            }
            let nominalContactSeconds =
                list.frame.height * abs(startY - endY) / CGFloat(step.velocity)
            guard nominalContactSeconds >= Self.minimumMeaningfulContactSeconds else {
                XCTFail("FST_FLICK_CONTACT_TOO_SHORT")
                throw LiveRunnerStop.workload
            }
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: startY))
            let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: endY))
            let conditions = ProcessInfo.processInfo
            let thermal = conditions.thermalState.rawValue
            let lowPower = conditions.isLowPowerModeEnabled
            let startMach = mach_absolute_time()
            start.press(
                forDuration: step.pressDuration,
                thenDragTo: end,
                withVelocity: XCUIGestureVelocity(rawValue: CGFloat(step.velocity)),
                thenHoldForDuration: step.holdDuration
            )
            let endMach = mach_absolute_time()

            let (settledList, _) = try requireSettledPopulatedPage(page, in: app)
            let after = try stableAnchors(in: settledList, page: page)
            guard anchorMoved(
                before: before,
                after: after,
                direction: direction.sign,
                minimumMovement: Self.minimumFlickMovement,
                minimumMatchingNodes: 1
            ) else {
                XCTFail("Suggestions content movement could not be verified.")
                throw LiveRunnerStop.movement
            }
            gestures.append(
                FlickGestureEvidence(
                    index: gestures.count + 1,
                    direction: direction,
                    startMach: startMach,
                    endMach: endMach,
                    moved: true,
                    thermal: thermal,
                    lowPower: lowPower
                )
            )
        }
        attachFlicks(gestures, page: page)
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

        let listFrame = list.frame
        var evidence: [RowEvidence] = []
        func visit(_ node: XCUIElementSnapshot) {
            if node.elementType == .button, node.identifier.hasPrefix(Self.rowIdentifierPrefix),
               !node.frame.isEmpty, listFrame.contains(CGPoint(x: node.frame.midX, y: node.frame.midY)) {
                evidence.append(RowEvidence(identity: node.identifier, frame: node.frame))
            }
            node.children.forEach(visit)
        }
        visit(try list.snapshot())
        // Check an actual hit, but don't ask the phone to rebuild its accessibility tree for every offscreen row.
        let rows = list.descendants(matching: .button)
        let nearestFirst = evidence.sorted { abs($0.frame.midY - listFrame.midY) < abs($1.frame.midY - listFrame.midY) }
        guard nearestFirst.contains(where: { rows.matching(identifier: $0.identity).firstMatch.isHittable }) else {
            XCTFail("A visible Suggestions row hit is required.")
            throw LiveRunnerStop.page
        }
        return (list, evidence)
    }

    /// Resolves one registered native list and proves a hittable visible row.
    @MainActor
    private func requirePopulatedVisiblePage(
        _ page: PageContract, in app: XCUIApplication
    ) throws -> (XCUIElement, [RowEvidence]) {
        guard let current = try visiblePageIfReady(page, in: app) else {
            XCTFail("A visible native page list and row are required.")
            throw LiveRunnerStop.page
        }
        return current
    }

    /// Returns current AX evidence without turning a transient coast snapshot into a failure.
    @MainActor
    private func visiblePageIfReady(
        _ page: PageContract, in app: XCUIApplication
    ) throws -> (XCUIElement, [RowEvidence])? {
        let collection = app.collectionViews[page.listIdentifier]
        let list = collection.exists ? collection : app.scrollViews[page.listIdentifier]
        guard list.waitForExistence(timeout: 3), list.isHittable else { return nil }
        let listFrame = list.frame
        var evidence: [RowEvidence] = []
        func visit(_ node: XCUIElementSnapshot) {
            if node.elementType == .button, node.identifier.hasPrefix(page.rowIdentifierPrefix),
               !node.frame.isEmpty, listFrame.contains(CGPoint(x: node.frame.midX, y: node.frame.midY)) {
                evidence.append(RowEvidence(identity: node.identifier, frame: node.frame))
            }
            node.children.forEach(visit)
        }
        visit(try list.snapshot())
        evidence.sort { $0.identity < $1.identity }
        let rows = list.descendants(matching: .button)
        guard evidence.contains(where: { rows.matching(identifier: $0.identity).firstMatch.isHittable }) else {
            return nil
        }
        return (list, evidence)
    }

    /// Waits for accessibility geometry to become idle instead of sleeping for a guessed coast duration.
    @MainActor
    private func requireSettledPopulatedPage(
        _ page: PageContract, in app: XCUIApplication
    ) throws -> (XCUIElement, [RowEvidence]) {
        let deadline = Date().addingTimeInterval(8)
        var previous: [RowEvidence] = []
        var stableSamples = 0
        while Date() < deadline {
            guard let current = try visiblePageIfReady(page, in: app) else {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                continue
            }
            if sameVisibleRows(previous, current.1) {
                stableSamples += 1
            } else {
                previous = current.1
                stableSamples = 0
            }
            if stableSamples >= 3 { return current }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTFail("Suggestions did not settle to a visible native list and hittable row.")
        throw LiveRunnerStop.page
    }

    private func sameVisibleRows(_ earlier: [RowEvidence], _ later: [RowEvidence]) -> Bool {
        earlier.count == later.count && earlier.allSatisfy { prior in
            later.contains {
                $0.identity == prior.identity
                    && abs($0.frame.midX - prior.frame.midX) < 0.5
                    && abs($0.frame.midY - prior.frame.midY) < 0.5
                    && abs($0.frame.width - prior.frame.width) < 0.5
                    && abs($0.frame.height - prior.frame.height) < 0.5
            }
        }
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

    /// Captures unique rows or categories, including retained offscreen nodes.
    ///
    /// - Parameter list: The native Suggestions list.
    /// - Returns: Anonymous-in-process identity and frame evidence.
    @MainActor
    private func stableAnchors(in list: XCUIElement) throws -> [RowEvidence] {
        try stableAnchors(in: list, page: Self.suggestionsContract)
    }

    /// Captures unique row or category nodes for a registered page.
    @MainActor
    private func stableAnchors(in list: XCUIElement, page: PageContract) throws -> [RowEvidence] {
        var candidates: [RowEvidence] = []
        func visit(_ node: XCUIElementSnapshot) {
            let frame = node.frame
            if (node.identifier.hasPrefix(page.rowIdentifierPrefix)
                || node.identifier.hasPrefix(page.stableIdentifierPrefix)),
               !frame.isNull, !frame.isEmpty {
                candidates.append(RowEvidence(identity: node.identifier, frame: frame))
            }
            node.children.forEach(visit)
        }
        visit(try list.snapshot())
        let counts = Dictionary(candidates.map { ($0.identity, 1) }, uniquingKeysWith: +)
        return candidates.filter { counts[$0.identity] == 1 }
    }

    /// Requires two distinct stable-size nodes to move together by the nominal distance.
    ///
    /// - Parameters:
    ///   - before: Unique native nodes before contact.
    ///   - after: Unique native nodes after contact.
    ///   - direction: Expected sign of content movement.
    /// - Returns: Whether consistent substantial movement was observed.
    @MainActor
    private func anchorMoved(
        before: [RowEvidence], after: [RowEvidence], direction: CGFloat
    ) -> Bool {
        anchorMoved(
            before: before,
            after: after,
            direction: direction,
            minimumMovement: Self.sustainedVelocity * Self.minimumSustainedSeconds,
            minimumMatchingNodes: 2
        )
    }

    /// Requires stable nodes to move by the requested distance and direction.
    @MainActor
    private func anchorMoved(
        before: [RowEvidence],
        after: [RowEvidence],
        direction: CGFloat,
        minimumMovement: CGFloat,
        minimumMatchingNodes: Int
    ) -> Bool {
        let deltas = before.compactMap { prior -> CGFloat? in
            guard let current = after.first(where: { $0.identity == prior.identity }),
                  abs(current.frame.width - prior.frame.width) < 1,
                  abs(current.frame.height - prior.frame.height) < 1 else { return nil }
            let delta = (current.frame.midY - prior.frame.midY) * direction
            return delta >= minimumMovement ? delta : nil
        }
        return deltas.enumerated().contains { index, delta in
            let agreeing = deltas.dropFirst(index + 1).filter { abs($0 - delta) < 2 }.count + 1
            return agreeing >= minimumMatchingNodes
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

    /// Adds a variable-length fixed-schema receipt for the generic native flick path.
    @MainActor
    private func attachFlicks(_ gestures: [FlickGestureEvidence], page: PageContract) {
        let entries = gestures.map {
            "{\"index\":\($0.index),\"direction\":\"\($0.direction.rawValue)\","
                + "\"start_mach\":\($0.startMach),\"end_mach\":\($0.endMach),\"moved\":\($0.moved)}"
        }
        let conditions = gestures.map {
            "{\"thermal\":\($0.thermal),\"low_power\":\($0.lowPower)}"
        }
        let json = "{\"version\":2,\"page\":\"\(page.page)\",\"gestures\":["
            + entries.joined(separator: ",") + "],\"conditions\":["
            + conditions.joined(separator: ",") + "]}"
        let attachment = XCTAttachment(data: Data(json.utf8), uniformTypeIdentifier: "public.json")
        attachment.name = "live-page-flicks"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private static var suggestionsContract: PageContract {
        pageContracts[0]
    }

    @MainActor
    private func configuredPageContract() throws -> PageContract {
        let name = ProcessInfo.processInfo.environment["FST_LIVE_PAGE"]?.lowercased() ?? "suggestions"
        guard let page = Self.pageContracts.first(where: { $0.page == name }) else {
            XCTFail("FST_SETUP_PAGE_UNAVAILABLE")
            throw LiveRunnerStop.page
        }
        return page
    }

    @MainActor
    private func configuredGesturePlan() throws -> LiveScrollGesturePlan {
        let raw: String
        if let configured = ProcessInfo.processInfo.environment["FST_LIVE_SCROLL_PLAN"] {
            raw = configured
        } else {
            let pattern = ProcessInfo.processInfo.environment["FST_LIVE_FLICKS_PATTERN"]
                ?? Self.defaultFlickPattern
            let velocity = ProcessInfo.processInfo.environment["FST_LIVE_FLICKS_VELOCITY"]
                .flatMap(Double.init) ?? Double(Self.defaultFlickVelocity)
            let tokens = pattern.split(separator: ",")
            let steps = tokens.compactMap { token -> String? in
                let direction = String(token).trimmingCharacters(in: .whitespaces)
                guard direction == "forward" || direction == "reverse" else { return nil }
                return """
                {"direction":"\(direction)","start_y":\(direction == "forward" ? 0.92 : 0.12),
                "end_y":\(direction == "forward" ? 0.12 : 0.92),"velocity":\(velocity),
                "press_duration":0.05,"hold_duration":0}
                """
            }
            raw = steps.count == tokens.count
                ? "{\"workload\":\"flicks\",\"gestures\":[\(steps.joined(separator: ","))]}"
                : "{}"
        }
        guard let data = raw.data(using: .utf8),
              let plan = try? JSONDecoder().decode(LiveScrollGesturePlan.self, from: data),
              ["flicks", "sustained-drags"].contains(plan.workload),
              1...8 ~= plan.gestures.count,
              plan.gestures.allSatisfy({
                  250...10_000 ~= $0.velocity
                      && 0.05...0.95 ~= $0.startY
                      && 0.05...0.95 ~= $0.endY
                      && abs($0.startY - $0.endY) >= 0.25
                      && 0...1 ~= $0.pressDuration
                      && 0...0.25 ~= $0.holdDuration
              }) else {
            XCTFail("FST_FLICK_PATTERN_INVALID")
            throw LiveRunnerStop.workload
        }
        return plan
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

private struct FlickGestureEvidence {
    let index: Int
    let direction: FlickDirection
    let startMach: UInt64
    let endMach: UInt64
    let moved: Bool
    let thermal: Int
    let lowPower: Bool
}

private struct PageContract {
    let page: String
    let tab: String
    let listIdentifier: String
    let rowIdentifierPrefix: String
    let stableIdentifierPrefix: String
}

private enum FlickDirection: String, Decodable {
    case forward
    case reverse

    var sign: CGFloat {
        self == .forward ? -1 : 1
    }
}

private struct LiveScrollGesturePlan: Decodable {
    let workload: String
    let gestures: [LiveScrollGestureStep]
}

private struct LiveScrollGestureStep: Decodable {
    let direction: FlickDirection
    let startY: Double
    let endY: Double
    let velocity: Double
    let pressDuration: Double
    let holdDuration: Double

    enum CodingKeys: String, CodingKey {
        case direction
        case startY = "start_y"
        case endY = "end_y"
        case velocity
        case pressDuration = "press_duration"
        case holdDuration = "hold_duration"
    }
}

private enum LiveRunnerStop: Error {
    case appState
    case page
    case movement
    case workload
}
