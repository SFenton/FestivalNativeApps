import UIKit
import Vision
import XCTest

/// Rival Detail while the service publishes (#95), on iPhone, iPad and iPhone Duo (#444).
///
/// #95 made a rival open during a publish: the detail read answers the freeze's 503 and
/// the comparison is rebuilt from `/rivals/all`; when that has no samples the page keeps
/// the auto-retry state. These journeys open that page on a device against
/// `tools/mock_service.py` (`fixture-riv-frozen`: detail reads 503, `/rivals/all`
/// answers; `fixture-riv-503`: every Rivals read 503) through the Lead+Bass combo scope
/// the Rivals hub uses, and check what only a device shows: the iOS accessibility tree's
/// names and reading order, hit regions at 44 pt (HIG Accessibility: "Strive for the
/// platform's recommended minimum control size", 44x44 pt on iOS and iPadOS), Dynamic
/// Type at the largest accessibility size, and `performAccessibilityAudit`. The macOS
/// hosted `RivalDetailAccessibilityTests` pin roles (headings, buttons) and the loading
/// state in `swift test`.
///
/// The same class runs on each device class, so its assertions hold at every width:
/// compact (iPhone, the folded iPhone Duo) and regular (iPad full screen).
/// `apple-ci` runs it on an iPhone 17 Pro, an iPad Pro 11-inch and an iPhone Duo
/// (folded) simulator ([CI journeys](../../../.agents/testing/apple/xcuitest.md#ci-journeys)).
/// Locally: `python3 tools/mock_service.py` (port 8765, or `TEST_RUNNER_FST_FIXTURE_URL`), then
/// `python3 tools/ios_sim.py uitest --device iphone|ipad|duo --app phone --fail-on-skip --only RivalDetailFrozenAccessibilityJourneyTests`
/// (`--pose folded` on the Duo).
final class RivalDetailFrozenAccessibilityJourneyTests: XCTestCase {
    // MARK: - Fixture

    /// The rival `/rivals/all` describes for `fixture-riv-frozen` (`mock_service.FROZEN_RIVAL_ID`).
    private static let rivalId = "frozenrival9"

    /// Every comparison row the fallback builds, by spoken name. Fixture Pulse is shared
    /// on Lead and Bass, so only the instrument tells its two rows apart. A row can appear
    /// in more than one card (Closest Battles and Almost Passed, say).
    private static let rowNames: Set<String> = [
        "Fixture Pulse, Lead, you rank 10, Rival Nine ranks 11, you lead",
        "Fixture Pulse, Bass, you rank 12, Rival Nine ranks 10, Rival Nine leads",
        "Fixture Orbit, Lead, you rank 3, Rival Nine ranks 20, you lead",
    ]

    /// The row the growth check measures (first row of Closest Battles).
    private static let firstRow = "Fixture Pulse, Lead, you rank 10, Rival Nine ranks 11, you lead"

    /// The largest accessibility text size (AX5).
    private static let ax5 = UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue

    /// Launch straight onto Rival Detail with the hub's Lead+Bass combo scope.
    ///
    /// - Parameters:
    ///   - player: The selected fixture player, whose suffix picks the Rivals scenario.
    ///   - contentSize: A `UIContentSizeCategory` raw value, or nil for the default.
    /// - Returns: The launched app.
    @MainActor
    private func launch(player: String, contentSize: String? = nil) -> XCUIApplication {
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": ProcessInfo.processInfo.environment["FST_FIXTURE_URL"] ?? "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_PROFILE": "\(player):Fixture Riv",
            "FST_DEBUG_ROUTE": "rivalDetail:\(Self.rivalId):combo:03:Solo_Guitar,Solo_Bass",
        ])
        if let contentSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize]
        }
        app.launch()
        return app
    }

    // MARK: - Tree helpers

    /// One accessibility element, in the order the tree lists it.
    private struct Node {
        let type: XCUIElement.ElementType
        let identifier: String
        let label: String
        let frame: CGRect
    }

    /// One accessibility snapshot of the app, retried when it throws
    /// (`FestivalApp.snapshot(of:within:until:)`).
    ///
    /// The journey reads every frame, label and wait from snapshots like this, never from a
    /// live `XCUIElement`: on the folded Duo's starved runner a live `exists` (the pinned
    /// title inside the audit) or `.any` wait (Song Detail after the row tap) hung past
    /// XCTest's retries on both attempts of release 2611.09's apple-ci (#698; #693, #694).
    ///
    /// - Parameter app: The running app.
    /// - Returns: The app's snapshot.
    /// - Throws: The snapshot error once its retries run out.
    @MainActor
    private func tree(_ app: XCUIApplication) throws -> any XCUIElementSnapshot {
        try FestivalApp.snapshot(of: app, within: FestivalApp.budget(10)) { _ in true }
    }

    /// The window's frame in a snapshot, as `app.windows.firstMatch` would report it.
    ///
    /// - Parameter root: The app's snapshot.
    /// - Returns: The first window's frame.
    /// - Throws: When the snapshot holds no window.
    @MainActor
    private func windowFrame(in root: any XCUIElementSnapshot) throws -> CGRect {
        try XCTUnwrap(FestivalApp.nodes(in: root) { $0.elementType == .window }.first, "the app's window").frame
    }

    /// The first row's frame in a snapshot, or nil when it is not in the tree.
    @MainActor
    private func firstRowFrame(in root: any XCUIElementSnapshot) -> CGRect? {
        FestivalApp.nodes(in: root) { $0.elementType == .button && $0.label == Self.firstRow }.first?.frame
    }

    /// The app's accessibility tree depth first, as VoiceOver stops on it (reading order).
    ///
    /// A button is one stop: XCUITest lists the views inside its label (a row's instrument
    /// icon and texts) as its children, but VoiceOver reads the button's own name and never
    /// visits them, so the walk does not descend into buttons.
    @MainActor
    private func readingOrder(_ app: XCUIApplication) throws -> [Node] {
        readingOrder(of: try tree(app))
    }

    /// The reading order of a snapshot already taken.
    @MainActor
    private func readingOrder(of root: any XCUIElementSnapshot) -> [Node] {
        var nodes: [Node] = []
        func walk(_ snapshot: any XCUIElementSnapshot) {
            nodes.append(Node(
                type: snapshot.elementType, identifier: snapshot.identifier,
                label: snapshot.label, frame: snapshot.frame
            ))
            guard snapshot.elementType != .button else { return }
            snapshot.children.forEach(walk)
        }
        walk(root)
        return nodes
    }

    /// The comparison rows: buttons whose name carries both ranks.
    private func rows(_ nodes: [Node]) -> [Node] {
        nodes.filter { $0.type == .button && $0.label.contains(", you rank ") }
    }

    /// The category "View All" buttons.
    private func viewAlls(_ nodes: [Node]) -> [Node] {
        nodes.filter {
            $0.identifier.hasPrefix("fst.rival-detail.category.") && $0.identifier.hasSuffix(".view-all")
        }
    }

    /// Wait until the rebuilt comparison shows its first row and has settled: the cards
    /// stagger in (`load-transition`), and on the CI runner a row that already exists can
    /// still be fading in, with its card's frames still moving.
    ///
    /// - Returns: The settled snapshot, to read the page's names, order and frames from.
    @MainActor
    @discardableResult
    private func waitForRows(
        _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) throws -> any XCUIElementSnapshot {
        let shown = try FestivalApp.snapshot(of: app, within: FestivalApp.budget(30)) { firstRowFrame(in: $0) != nil }
        XCTAssertNotNil(firstRowFrame(in: shown), "the frozen detail was not rebuilt from /rivals/all", file: file, line: line)
        // Settled once two snapshots in a row agree on every row and View All frame.
        var previous = ""
        for _ in 0..<10 {
            let root = try tree(app)
            let nodes = readingOrder(of: root)
            let signature = (rows(nodes) + viewAlls(nodes)).map { "\($0.label)\($0.frame)" }.joined()
            if signature == previous { return root }
            previous = signature
            Thread.sleep(forTimeInterval: FestivalApp.budget(0.25))
        }
        XCTFail("the rows never settled", file: file, line: line)
        return shown
    }

    /// Tap the first row in the middle of its part between the bars and wait for Song Detail:
    /// proof that the row takes a tap. XCUI's `isHittable` stays false for this settled,
    /// unobscured row on the CI iPad runtime (apple-ci run 37896597940), so the journey taps
    /// like a user instead. Not at the row's centre: an AX5 row is about 440 pt tall, and
    /// below #604's page title its centre sits under the iPhone's floating page tools.
    /// The row, the bars and Song Detail are read from retried snapshots (#698).
    ///
    /// - Parameters:
    ///   - app: Rival Detail, its rows shown.
    ///   - top: The row's resting top before the audit; the audit evidence drags the page
    ///     (`pageContrastFloor`), so the journey scrolls back there first.
    ///   - message: The assertion's message.
    @MainActor
    private func firstRowOpensItsSong(
        _ app: XCUIApplication, restingAt top: CGFloat, _ message: String,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let isBack = { (root: any XCUIElementSnapshot) in self.firstRowFrame(in: root).map { $0.minY >= top - 0.5 } ?? false }
        for _ in 0..<8 {
            if try isBack(tree(app)) { break }
            app.swipeDown()
        }
        // A swipe can still be settling: wait briefly for the row to rest, then assert where it is.
        let root = try FestivalApp.snapshot(of: app, within: FestivalApp.budget(5)) {
            self.firstRowFrame(in: $0).map { abs($0.minY - top) <= 1 } ?? false
        }
        let frame = try XCTUnwrap(firstRowFrame(in: root), "\(message): the row is shown", file: file, line: line)
        XCTAssertEqual(frame.minY, top, accuracy: 1, "\(message): back where it rested", file: file, line: line)
        let band = try screenTexts(in: root)
        let visible = (max(frame.minY, band.top), min(frame.maxY, band.bottom))
        XCTAssertGreaterThanOrEqual(
            visible.1 - visible.0, 44 - 0.5, "\(message): a 44 pt part of the row between the bars \(frame)",
            file: file, line: line
        )
        let point = CGPoint(x: frame.midX, y: (visible.0 + visible.1) / 2)
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
        let songDetail = ["fst.song-detail.hero-title", "fst.song-detail.loading"]
        let opened = { (root: any XCUIElementSnapshot) in songDetail.contains { FestivalApp.contains($0, in: root) } }
        let after = try FestivalApp.snapshot(of: app, within: FestivalApp.budget(20), until: opened)
        XCTAssertTrue(opened(after), message, file: file, line: line)
    }

    /// The `Retry-After` of the mock's Rivals freeze (`mock_service.RIVALS_FREEZE_RETRY_AFTER`):
    /// the first countdown starts there, and a retry that fails again backs off to the 300 s cap.
    private static let freezeRetryAfter = 240

    /// The seconds a countdown's spoken label counts.
    ///
    /// - Parameter label: "Trying again automatically in N seconds".
    /// - Returns: N, or nil when the label holds no number.
    static func countdownSeconds(_ label: String) -> Int? {
        label.split(separator: " ").lazy.compactMap { Int($0) }.first
    }

    /// Bring Retry Now to rest between the bars, reading only retried snapshots: an app-rooted
    /// drag moves the page half the band toward it, and it has arrived once it lies inside
    /// the band and two snapshots agree on its frame.
    ///
    /// The journey used to wait on the live `retry.isHittable`: on the CI iPhone each live
    /// query took 15–20 s, the state's 30 s automatic retry reloaded the page under it, and
    /// XCUI failed with "Activation point invalid" (release 2611.09's apple-ci, #699; #682).
    ///
    /// - Parameters:
    ///   - app: The retry state, shown.
    ///   - message: What the failure names.
    /// - Returns: The settled snapshot, with Retry Now between the bars.
    @MainActor
    @discardableResult
    private func revealRetry(
        _ app: XCUIApplication, _ message: String, file: StaticString = #filePath, line: UInt = #line
    ) throws -> any XCUIElementSnapshot {
        var previous: CGRect?
        for _ in 0..<16 {
            let root = try tree(app)
            let window = try windowFrame(in: root)
            let band = try screenTexts(in: root)
            guard let frame = FestivalApp.node("fst.service-status.retry", in: root)?.frame else {
                Thread.sleep(forTimeInterval: FestivalApp.budget(0.25))
                previous = nil
                continue
            }
            let between = frame.minY >= band.top - 0.5 && frame.maxY <= band.bottom + 0.5
                && frame.minX >= window.minX - 0.5 && frame.maxX <= window.maxX + 0.5
            if between, frame == previous { return root }
            previous = frame
            if between {
                Thread.sleep(forTimeInterval: FestivalApp.budget(0.25))
                continue
            }
            // 40 pt inside the band, never from the window edge (the system's home gesture).
            let span = (band.bottom - band.top - 40) / 2
            let up = frame.maxY > band.bottom
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: window.midX, dy: up ? band.bottom - 40 : band.top + 40))
            let finish = start.withOffset(CGVector(dx: 0, dy: up ? -span : span))
            start.press(forDuration: 0.05, thenDragTo: finish, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTFail("\(message): Retry Now never rested between the bars", file: file, line: line)
        return try tree(app)
    }

    /// Tap Retry Now like a user and prove the tap ran: still in the first countdown (at most
    /// the freeze's `Retry-After`), the retry's 503 backs the next countdown off past it.
    /// The mock's freeze outlasts the journey, so no automatic retry can stand in (#699).
    ///
    /// - Parameters:
    ///   - app: The retry state, after its checks and audit.
    ///   - message: The assertion's message.
    @MainActor
    private func retryNowTakesATap(
        _ app: XCUIApplication, _ message: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let root = try revealRetry(app, message, file: file, line: line)
        let seconds = { (root: any XCUIElementSnapshot) in
            FestivalApp.node("fst.service-status.countdown", in: root).flatMap { Self.countdownSeconds($0.label) }
        }
        let before = try XCTUnwrap(seconds(root), "\(message): the freeze counts down", file: file, line: line)
        XCTAssertLessThanOrEqual(before, Self.freezeRetryAfter, "\(message): still the first countdown", file: file, line: line)
        let frame = try XCTUnwrap(FestivalApp.node("fst.service-status.retry", in: root)).frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
        let backedOff = { (root: any XCUIElementSnapshot) in (seconds(root) ?? 0) > Self.freezeRetryAfter }
        let after = try FestivalApp.snapshot(of: app, within: FestivalApp.budget(30), until: backedOff)
        XCTAssertTrue(backedOff(after), message, file: file, line: line)
    }

    /// Attach a named screenshot that the result bundle keeps.
    @MainActor
    private func record(_ app: XCUIApplication, name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    // MARK: - Audit evidence

    /// One static text on screen, and whether it belongs to the bars (navigation bar, tab
    /// bar, page tools) rather than the scrolling page.
    private struct ScreenText {
        let identifier: String
        let label: String
        let frame: CGRect
        let chrome: Bool
    }

    /// Every static text the tree holds (inside buttons too), once each, and the clear band
    /// between the bars where page text is drawn without their scroll-edge dimming. A text
    /// at most 2 pt across draws no glyph: the bar reports the navigation title at the 1 pt
    /// placeholder that holds the pinned title's slot until the in-list title scrolls away
    /// (`InstrumentPageTitleToolbarItem`, #604; `DuoSongTitleJourneyTests.visibleBarTitles`).
    ///
    /// - Parameter app: The app on the audited page.
    /// - Returns: The texts and the band's top and bottom, in window points.
    @MainActor
    private func screenTexts(_ app: XCUIApplication) throws -> (texts: [ScreenText], top: CGFloat, bottom: CGFloat) {
        try screenTexts(in: tree(app))
    }

    /// ``screenTexts(_:)`` of a snapshot already taken.
    @MainActor
    private func screenTexts(
        in root: any XCUIElementSnapshot
    ) throws -> (texts: [ScreenText], top: CGFloat, bottom: CGFloat) {
        let window = try windowFrame(in: root)
        var top = window.minY, bottom = window.maxY
        var seen: Set<String> = []
        var texts: [ScreenText] = []
        func walk(_ node: any XCUIElementSnapshot, inChrome: Bool) {
            let isChrome = [.navigationBar, .tabBar].contains(node.elementType) || node.identifier == "fst.page-tools"
            // On iPad the tab bar moves to the top and its element can span the whole window
            // or none of it; only a real strip bounds the clear band.
            let isStrip = !node.frame.isEmpty && node.frame.height < window.height / 3
            if isChrome, isStrip {
                if node.frame.midY < window.midY { top = max(top, node.frame.maxY) } else { bottom = min(bottom, node.frame.minY) }
            }
            if node.elementType == .staticText, !node.label.isEmpty, node.frame.width > 2, node.frame.height > 2,
               seen.insert("\(node.label)|\(node.frame)").inserted {
                texts.append(ScreenText(identifier: node.identifier, label: node.label, frame: node.frame, chrome: inChrome || isChrome))
            }
            node.children.forEach { walk($0, inChrome: inChrome || isChrome) }
        }
        walk(root, inChrome: false)
        return (texts, top, bottom)
    }

    /// Rendered contrast of one frame in a screenshot (`SongsUITestSupport.measuredTextContrast`:
    /// median pixel = surface, 99th percentile = glyphs), or nil without 100 glyph pixels.
    @MainActor
    private func renderedContrast(of frame: CGRect, in image: CGImage, window: CGRect) throws -> Double? {
        let visible = frame.intersection(window)
        guard !visible.isEmpty else { return nil }
        let scaleX = Double(image.width) / window.width
        let scaleY = Double(image.height) / window.height
        let cropRect = CGRect(
            x: (visible.minX - window.minX) * scaleX, y: (visible.minY - window.minY) * scaleY,
            width: visible.width * scaleX, height: visible.height * scaleY
        ).integral
        guard let crop = image.cropping(to: cropRect) else { return nil }
        let measured = try SongsUITestSupport.measuredTextContrast(in: SongsUITestSupport.bitmapPixels(crop))
        // A single 6-pt digit on a 2x iPad covers far fewer than 100 pixels, so the minimum
        // glyph coverage scales with the crop instead of being a fixed count.
        let minimumGlyph = max(24, crop.width * crop.height / 50)
        return measured.brightPixels >= minimumGlyph ? measured.ratio : nil
    }

    /// `unattributed-contrast-page-floor`: every static text renders at least 4.5:1. The bars'
    /// own texts are measured in place; page texts are measured in the clear band, scrolling
    /// the page by half the band until it stops, so each passes through it. Once scrolled, the
    /// band starts `scrollEdgeDepth` below the top bar, past its designed dimming (the iPhone
    /// CI run 38121401715 measured #558's rank pills at 2.3:1 just under the bar). A page text
    /// still under a bar at the end is reported unmeasured.
    ///
    /// - Parameter app: The audited app, at the top of its page.
    /// - Returns: Texts below 4.5:1 or never measured; empty when the floor holds.
    @MainActor
    private func pageContrastFloor(_ app: XCUIApplication) throws -> [String] {
        var problems: [String] = []
        var measured = 0
        var previous = ""
        for step in 0..<24 {
            let image = try XCTUnwrap(app.screenshot().image.cgImage)
            let root = try tree(app)
            let window = try windowFrame(in: root)
            let (texts, top, bottom) = try screenTexts(in: root)
            let signature = Self.floorSignature(texts.map { ($0.identifier, $0.label, $0.frame) })
            let atEnd = signature == previous
            // Once the page has scrolled, content within the top bar's scroll-edge depth is dimmed
            // by design (system soft edge + `TopEdgeScrim`, `scroll-edge` R6). Each drag moves the
            // page half the band, so a text there was measured lower in the band a step before.
            let clearTop = step == 0 ? top : top + Self.scrollEdgeDepth
            for text in texts where text.frame.intersects(window) {
                let clear = text.chrome ? step == 0 : (text.frame.minY >= clearTop - 0.5 && text.frame.maxY <= bottom + 0.5)
                if clear {
                    let ratio = try renderedContrast(of: text.frame, in: image, window: window)
                    if (ratio ?? 0) < 4.5 {
                        problems.append("'\(text.label)' \(text.frame) rendered \(ratio.map { String(format: "%.2f", $0) } ?? "unmeasured")")
                    }
                    measured += 1
                } else if atEnd, !text.chrome, text.frame.maxY > bottom + 0.5 {
                    problems.append("'\(text.label)' \(text.frame) stays under the bars, unmeasured")
                }
            }
            if atEnd { break }
            previous = signature
            // 40 pt inside the band: with no bottom bar (iPad) the band reaches the window edge,
            // where an upward drag is the system's home gesture.
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: window.midX, dy: bottom - 40))
            let finish = start.withOffset(CGVector(dx: 0, dy: -(bottom - top - 40) / 2))
            start.press(forDuration: 0.05, thenDragTo: finish, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        if measured == 0 { problems.append("no text to measure") }
        return problems
    }

    /// Where the page rests, for `pageContrastFloor`'s end check: each text by its identifier
    /// (its label when it has none) and vertical extent, which a drag that still scrolls moves.
    ///
    /// The retry state's countdown changes its label, and so its width, every second: keyed
    /// by label and whole frame, two captures never matched, the floor dragged all 24 times
    /// (85 s on the CI iPad) and outlived the state's 60 s auto-retry, whose fade-in left
    /// every text unmeasured (release 2611.09, #698).
    ///
    /// - Parameter texts: Each static text's identifier, label and frame, in tree order.
    /// - Returns: A string equal for two captures of the same resting page.
    static func floorSignature(_ texts: [(identifier: String, label: String, frame: CGRect)]) -> String {
        texts.map { "\($0.identifier.isEmpty ? $0.label : $0.identifier)@\($0.frame.minY),\($0.frame.height)" }
            .joined(separator: "|")
    }

    /// Run `performAccessibilityAudit` with the iPad lane's per-issue evidence rules
    /// (testing/apple/accessibility.md#ipad-audit-waivers), proved in this run:
    /// - contrast on an element in the clear band between the bars (`contrast-rendered`): its
    ///   text renders ≥ 4.5:1 in the screenshot taken before the audit (the audit misjudges
    ///   light text on the page's gradient backdrop);
    /// - contrast without an element, or on page text under a bar's scroll-edge dimming
    ///   (`unattributed-contrast-page-floor`): every static text of the page renders ≥ 4.5:1
    ///   once scrolled into the clear band (`pageContrastFloor`);
    /// - "partially unsupported" Dynamic Type on an element (`dynamic-type-grows`): the same
    ///   text is ≥ 1.35× taller at AX5 than at the default size, measured against
    ///   `baseline` (this audit is at AX5) or, for a default-size audit, returned as a
    ///   pending `Growth` that `resolveGrowth` checks on the test's own AX5 launch (no
    ///   extra launch: each one costs minutes on the CI runner);
    /// - "Text clipped" without an element in a default-size audit (`predicted-clipping`):
    ///   returned as pending, and the same launch's AX5 audit, which accepts no unattributed
    ///   clipping, must pass (#558's marquee rows draw whole at the default size);
    /// - Dynamic Type on static text inside the shown pinned bar title (`system-bar-title-size`,
    ///   #604): UIKit caps bar text and the title offers the Large Content Viewer;
    /// - "partially unsupported" Dynamic Type without an element
    ///   (`unattributed-dynamic-type-page-growth`): every page text shown at both sizes must be
    ///   ≥ 1.35× taller at AX5 (`pageGrowth`); a default-size audit returns it as pending for
    ///   the AX5 launch, an AX5 audit checks it against `baseline`. The audit reports the rows'
    ///   `.caption2` status pills and rank deltas this way (inside each row's single VoiceOver
    ///   element, so without an element): the style stays at the HIG's 11 pt minimum from
    ///   xSmall to Large and leaves body's proportions at other sizes, even as
    ///   `preferredFont(forTextStyle: .caption2)` (#710). The rows themselves must grow 1.35×.
    /// Every accepted issue is attached with its measurement; anything else fails.
    ///
    /// - Parameters:
    ///   - app: The app on the audited page.
    ///   - types: The audit types to run.
    ///   - baseline: Text heights at the default size (`textHeights`), for an AX5 audit;
    ///     nil for a default-size audit.
    /// - Returns: Dynamic Type and clipping flags of a default-size audit, still to grow at AX5.
    /// - Throws: An unaccepted audit issue or a missing screenshot.
    @MainActor
    @discardableResult
    private func audit(
        _ app: XCUIApplication, for types: XCUIAccessibilityAuditType, baseline: [String: CGFloat]? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> [Growth] {
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let root = try tree(app)
        let window = try windowFrame(in: root)
        let band = try screenTexts(in: root)
        // `system-bar-title-size`: the pinned title (#604) is bar text, which UIKit caps.
        // Read when each issue is raised, not before the audit: the leading title (#632)
        // can settle a few points after the screenshot (#659), so a stale frame missed it.
        // Read from a fresh snapshot, never a live `exists` (#698); an unreadable title is
        // not shown, so the flag needs the stricter growth proof.
        let pinnedFrame = { () -> CGRect in
            guard let now = try? self.tree(app), let title = FestivalApp.node(Self.pinnedTitle, in: now) else { return .null }
            let bar = FestivalApp.nodes(in: now) { $0.elementType == .navigationBar }.first?.frame ?? .null
            return title.frame.intersection(bar.insetBy(dx: 0, dy: -1))
        }
        var evidence: [String] = []
        var open: [String] = []
        var unattributedContrast = 0
        var unattributedDynamicType = 0
        var pending: [Growth] = []
        try app.performAccessibilityAudit(for: types) { issue in
            // Snapshot the flagged element once (testing/apple/xcuitest.md, #500).
            let element = try issue.element.map { try FestivalApp.snapshot(of: $0, within: FestivalApp.budget(10)) { _ in true } }
            let summary = "\(issue.compactDescription): '\(element?.label ?? "")' \(element?.frame ?? .zero)"
            let pinned = issue.auditType == .dynamicType && element?.elementType == .staticText ? pinnedFrame() : .null
            switch (issue.auditType, element) {
            case (.contrast, nil):
                unattributedContrast += 1
                return true
            case (.contrast, let element?) where element.frame.minY < band.top - 0.5 || element.frame.maxY > band.bottom + 0.5:
                // Under a bar its pixels are the bar's dimming, not the text's: the floor scrolls it clear.
                unattributedContrast += 1
                evidence.append("under a bar, measured by the page floor: \(summary)")
                return true
            case (.contrast, let element?):
                let ratio = try self.renderedContrast(of: element.frame, in: image, window: window)
                guard let ratio, ratio >= 4.5 else {
                    open.append("\(summary), rendered \(ratio.map { String(format: "%.2f", $0) } ?? "unmeasured")")
                    return true
                }
                evidence.append("contrast-rendered: \(summary), rendered \(String(format: "%.2f", ratio)):1")
                return true
            case (.dynamicType, nil):
                if baseline == nil {
                    pending.append(Growth(key: "", height: 0, summary: summary, rule: Self.pageGrowth))
                } else {
                    unattributedDynamicType += 1
                }
                return true
            case (.textClipped, nil) where baseline == nil:
                // A default-size prediction that text "may be clipped at larger sizes", with no
                // element to measure: checked where it points, by the AX5 clipping audit of the
                // same launch, which accepts no unattributed clipping (Drawer journey precedent).
                pending.append(Growth(key: "", height: 0, summary: summary, rule: Self.predictedClipping))
                return true
            case (.dynamicType, let element?) where element.elementType == .staticText
                && Self.contains(pinned, element.frame):
                // UIKit caps the text a bar hosts; the pinned copy offers the Large Content Viewer
                // (testing/apple/accessibility.md `system-bar-title-size`, as `RivalsJourneyTests`).
                evidence.append("system-bar-title-size: \(summary), inside the pinned title \(pinned)")
                return true
            case (.textClipped, let element?), (.dynamicType, let element?):
                var summary = summary
                if issue.auditType == .textClipped {
                    // `text-clipped-whole`: the flagged text is drawn whole in this capture (read
                    // back, no ellipsis) and still grows at AX5, like a Dynamic Type flag.
                    let drawn = self.recognizedText(in: element.frame, image: image, window: window)
                    guard Self.showsWhole(element.label, in: drawn) else {
                        open.append("\(summary), drawn '\(drawn ?? "")'")
                        return true
                    }
                    summary += ", drawn '\(drawn ?? "")'"
                }
                let rule = issue.auditType == .textClipped ? "text-clipped-whole" : "dynamic-type-grows"
                guard let baseline else {
                    pending.append(Growth(
                        key: element.identifier.isEmpty ? element.label : element.identifier,
                        height: element.frame.height, summary: summary, rule: rule
                    ))
                    return true
                }
                let regular = baseline[element.identifier] ?? baseline[element.label]
                guard let regular, element.frame.height >= regular * 1.35 else {
                    open.append("\(summary), default height \(regular.map { "\($0)" } ?? "unknown")")
                    return true
                }
                evidence.append("\(rule): \(summary), \(regular) → \(element.frame.height) pt")
                return true
            default:
                open.append(summary)
                return true
            }
        }
        if unattributedContrast > 0 {
            let floor = try pageContrastFloor(app)
            open += floor.map { "unattributed contrast (\(unattributedContrast)): \($0)" }
            if floor.isEmpty { evidence.append("unattributed-contrast-page-floor: \(unattributedContrast) flags, every text ≥ 4.5:1") }
        }
        if unattributedDynamicType > 0, let baseline {
            let growth = try pageGrowth(from: baseline, in: root)
            evidence.append("\(Self.pageGrowth): \(unattributedDynamicType) flags without an element")
            evidence += growth.evidence
            open += growth.open
        }
        attach(evidence, name: "audit-evidence")
        XCTAssertEqual(open, [], "open audit issues", file: file, line: line)
        return pending
    }

    /// Whether `frame` lies inside the shown pinned title's frame, within a point.
    ///
    /// - Parameters:
    ///   - pinned: The pinned title's frame in the bar, or `.null` when it is not shown.
    ///   - frame: The flagged element's frame.
    /// - Returns: True when the title is shown and holds the frame.
    private static func contains(_ pinned: CGRect, _ frame: CGRect) -> Bool {
        !pinned.isNull && pinned.insetBy(dx: -1, dy: -1).contains(frame)
    }

    /// Identifier of Rival Detail's pinned bar title (`InstrumentPageTitleToolbarItem`, #604).
    private static let pinnedTitle = "fst.rival-detail.pinned-title"

    /// Rule of an unattributed default-size clipping prediction, resolved by the AX5 audit.
    private static let predictedClipping = "predicted-clipping"

    /// Rule of an unattributed default-size Dynamic Type flag, resolved by the page's growth.
    private static let pageGrowth = "unattributed-dynamic-type-page-growth"

    /// Depth below the top bar that the page's scroll-edge treatment dims once content scrolls
    /// under it: `TopEdgeScrim` ends by the Quick Links landing line, bar + 32 pt
    /// (`QuickLinks.defaultActivationOffset`, `scroll-edge` R6).
    private static let scrollEdgeDepth: CGFloat = 32

    /// A default-size Dynamic Type or clipping flag, accepted once the same text is ≥ 1.35×
    /// taller at AX5 (or, for a `predictedClipping` flag, once the AX5 audit finds no clipping).
    private struct Growth {
        let key: String
        let height: CGFloat
        let summary: String
        let rule: String
    }

    /// Check a default-size audit's pending flags against the AX5 launch's text heights.
    ///
    /// - Parameters:
    ///   - pending: The flags `audit` returned at the default size.
    ///   - large: `textHeights` of the same page at AX5, at the top of the page.
    ///   - regular: `textHeights` of the page at the default size.
    ///   - settled: The AX5 snapshot `large` was read from.
    @MainActor
    private func resolveGrowth(
        _ pending: [Growth], at large: [String: CGFloat], from regular: [String: CGFloat],
        in settled: any XCUIElementSnapshot, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        guard !pending.isEmpty else { return }
        var evidence: [String] = []
        var open: [String] = []
        if pending.contains(where: { $0.rule == Self.pageGrowth }) {
            let growth = try pageGrowth(from: regular, in: settled)
            evidence += growth.evidence
            open += growth.open
        }
        for text in pending {
            if text.rule == Self.predictedClipping || text.rule == Self.pageGrowth {
                let check = text.rule == Self.pageGrowth ? "the page's growth and " : ""
                evidence.append("\(text.rule): \(text.summary) → checked by \(check)this launch's AX5 audit")
                continue
            }
            guard let height = large[text.key], height >= text.height * 1.35 else {
                open.append("\(text.summary), AX5 height \(large[text.key].map { "\($0)" } ?? "unknown")")
                continue
            }
            evidence.append("\(text.rule): \(text.summary) → \(height) pt at AX5")
        }
        attach(evidence, name: "audit-evidence-ax5-growth")
        XCTAssertEqual(open, [], "default-size audit issues that do not grow at AX5", file: file, line: line)
    }

    /// `unattributed-dynamic-type-page-growth`: every page text shown both at the default
    /// size and in `root` (an AX5 snapshot) must be ≥ 1.35× taller in `root`. Bar texts are
    /// left out: UIKit caps them (`system-bar-title-size`).
    ///
    /// - Parameters:
    ///   - regular: `textHeights` of the page at the default size.
    ///   - root: A snapshot of the page at AX5.
    /// - Returns: Evidence lines for grown texts and open issues for the rest.
    @MainActor
    private func pageGrowth(
        from regular: [String: CGFloat], in root: any XCUIElementSnapshot
    ) throws -> (evidence: [String], open: [String]) {
        var large: [String: CGFloat] = [:]
        for text in try screenTexts(in: root).texts where !text.chrome && text.identifier != Self.pinnedTitle {
            let key = text.identifier.isEmpty ? text.label : text.identifier
            large[key] = min(large[key] ?? .infinity, text.frame.height)
        }
        let both = large.keys.filter { regular[$0] != nil }.sorted()
        guard !both.isEmpty else { return ([], ["\(Self.pageGrowth): no page text shown at both sizes"]) }
        var evidence: [String] = [], open: [String] = []
        for key in both {
            let before = regular[key]!, after = large[key]!
            if after >= before * 1.35 {
                evidence.append("\(Self.pageGrowth): '\(key)' \(before) → \(after) pt")
            } else {
                open.append("\(Self.pageGrowth): '\(key)' grew only \(before) → \(after) pt")
            }
        }
        return (evidence, open)
    }

    /// Keep audit evidence lines in the result bundle.
    private func attach(_ evidence: [String], name: String) {
        let note = XCTAttachment(string: evidence.joined(separator: "\n"))
        note.name = name
        note.lifetime = .keepAlways
        add(note)
    }

    /// Text Vision reads inside `frame` of a capture (padded by a few points), lines joined
    /// by spaces, or nil when the frame is off the capture.
    @MainActor
    private func recognizedText(in frame: CGRect, image: CGImage, window: CGRect) -> String? {
        let padded = frame.insetBy(dx: -4, dy: -3).intersection(window)
        guard !padded.isNull, padded.width >= 4, padded.height >= 4 else { return nil }
        let scaleX = Double(image.width) / window.width
        let scaleY = Double(image.height) / window.height
        let rect = CGRect(
            x: (padded.minX - window.minX) * scaleX, y: (padded.minY - window.minY) * scaleY,
            width: padded.width * scaleX, height: padded.height * scaleY
        ).integral
        guard let crop = image.cropping(to: rect) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0
        guard (try? VNImageRequestHandler(cgImage: crop, options: [:]).perform([request])) != nil else { return nil }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }

    /// Whether recognized text shows the whole label without an ellipsis: lowercased letters
    /// and digits only, one recognition error per ten characters (at least one) tolerated
    /// (`IPadAuditTextEvidence.showsWhole`'s rule).
    ///
    /// - Parameters:
    ///   - label: The element's label (its full text).
    ///   - recognized: Text read back from the capture.
    /// - Returns: True when the label is drawn in full.
    static func showsWhole(_ label: String, in recognized: String?) -> Bool {
        guard let recognized, !recognized.contains("…"), !recognized.contains("...") else { return false }
        func letters(_ text: String) -> [Character] { Array(text.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let wanted = letters(label), seen = letters(recognized)
        guard !wanted.isEmpty else { return false }
        // Sellers' approximate substring match: the fewest edits to find `wanted` anywhere in `seen`.
        var previous = Array(0...wanted.count)
        var best = wanted.count
        for character in seen {
            var current = [0]
            for (index, target) in wanted.enumerated() {
                current.append(min(previous[index + 1] + 1, current[index] + 1, previous[index] + (character == target ? 0 : 1)))
            }
            best = min(best, current[wanted.count])
            previous = current
        }
        return best <= max(1, wanted.count / 10)
    }

    /// Text heights by identifier, or by label without one (the smallest of repeats), for
    /// `audit`'s Dynamic Type baseline; the countdown's label changes every second. Buttons
    /// with an identifier count by it too: the audit can flag the button itself (Retry Now,
    /// `fst.service-status.retry`, #659), whose inner text has no identifier, and `Growth`
    /// keys a flag by its element's identifier.
    @MainActor
    private func textHeights(_ app: XCUIApplication) throws -> [String: CGFloat] {
        try textHeights(in: tree(app))
    }

    /// ``textHeights(_:)`` of a snapshot already taken.
    @MainActor
    private func textHeights(in root: any XCUIElementSnapshot) throws -> [String: CGFloat] {
        let heights: [String: CGFloat] = try screenTexts(in: root).texts.reduce(into: [:]) { heights, text in
            let key = text.identifier.isEmpty ? text.label : text.identifier
            heights[key] = min(heights[key] ?? .infinity, text.frame.height)
        }
        var buttons: [String: CGFloat] = [:]
        func walk(_ node: any XCUIElementSnapshot) {
            if node.elementType == .button, !node.identifier.isEmpty, node.frame.height > 2 {
                buttons[node.identifier] = min(buttons[node.identifier] ?? .infinity, node.frame.height)
            }
            node.children.forEach(walk)
        }
        walk(root)
        return heights.merging(buttons) { text, _ in text }
    }

    // MARK: - Rebuilt comparison

    /// Default text size: the rebuilt comparison reads like a normal one. Every song row is
    /// one button naming its song, instrument and both ranks (no separate instrument image,
    /// no leftover spinner or error); each card reads title → rows → "View All, <title>";
    /// rows and View All are at least 44 pt and inside the window; the page passes the full
    /// system audit, and a tap on the first row opens its song. Then the largest accessibility
    /// size: rows keep their full names, grow with their text (the rank comparison stacks one
    /// part per line), stay inside the window and 44 pt; the page passes the Dynamic Type,
    /// clipping and hit-region audits, and the first row still opens its song. One launch per size (each costs minutes on the CI runner).
    @MainActor
    func testFrozenRivalDetailNamesOrdersSizesAndGrowsItsRows() throws {
        continueAfterFailure = false
        let app = launch(player: "fixture-riv-frozen")
        // Every name, order and frame below comes from the one settled snapshot (#698).
        let settled = try waitForRows(app)
        let baseline = try textHeights(in: settled)
        let regularFrame = try XCTUnwrap(firstRowFrame(in: settled))
        let regularHeight = regularFrame.height
        let window = try windowFrame(in: settled)
        let nodes = readingOrder(of: settled)

        XCTAssertFalse(nodes.contains { $0.label == "Loading rival detail" }, "no spinner left")
        XCTAssertFalse(nodes.contains { $0.identifier.hasPrefix("fst.service-status") }, "no error state")
        let found = rows(nodes)
        XCTAssertEqual(Set(found.map(\.label)), Self.rowNames, "rows named with their instrument")
        XCTAssertFalse(
            nodes.contains { $0.type == .image && ["Lead", "Bass"].contains($0.label) },
            "the instrument icon belongs to its row, not a separate stop"
        )
        XCTAssertFalse(
            nodes.contains { $0.type != .button && Self.rowNames.contains($0.label) },
            "each row is one stop"
        )

        // Reading order: each card's title, then its rows, then its View All; cards top to bottom.
        let links = viewAlls(nodes)
        XCTAssertFalse(links.isEmpty, "every card ends with View All")
        var cardStart = 0
        var previousTop = -CGFloat.infinity
        for link in links {
            XCTAssertTrue(link.label.hasPrefix("View All, "), "View All names its card: \(link.label)")
            let title = String(link.label.dropFirst("View All, ".count))
            let linkIndex = try XCTUnwrap(nodes.firstIndex { $0.identifier == link.identifier })
            let titleIndex = try XCTUnwrap(
                nodes[cardStart..<linkIndex].firstIndex { $0.type == .staticText && $0.label == title },
                "\(title) reads before its rows and View All"
            )
            let cardRows = rows(Array(nodes[titleIndex..<linkIndex]))
            XCTAssertFalse(cardRows.isEmpty, "\(title): rows between its title and View All")
            XCTAssertEqual(
                Set(cardRows.map(\.label)).count, cardRows.count, "\(title): each row reads once: \(cardRows.map(\.label))"
            )
            let titleFrame = nodes[titleIndex].frame
            XCTAssertGreaterThan(titleFrame.minY, previousTop, "\(title): cards read top to bottom")
            for row in cardRows {
                XCTAssertGreaterThanOrEqual(row.frame.minY, titleFrame.maxY - 0.5, "\(row.label) sits below \(title)")
                XCTAssertLessThanOrEqual(row.frame.maxY, link.frame.minY + 0.5, "\(row.label) sits above View All")
            }
            previousTop = titleFrame.minY
            cardStart = linkIndex + 1
        }
        XCTAssertEqual(
            found.count, links.isEmpty ? 0 : rows(Array(nodes[0..<cardStart])).count, "every row belongs to a card"
        )

        // Target size: 44 pt rows and View All, wholly inside the window.
        for target in found + links {
            XCTAssertGreaterThanOrEqual(target.frame.height, 44 - 0.5, "\(target.label) target height")
            XCTAssertGreaterThanOrEqual(target.frame.width, 44, "\(target.label) target width")
            XCTAssertGreaterThanOrEqual(target.frame.minX, window.minX - 0.5, "\(target.label) inside the window")
            XCTAssertLessThanOrEqual(target.frame.maxX, window.maxX + 0.5, "\(target.label) inside the window")
        }

        record(app, name: "rival-detail-frozen-a11y-default")
        let pending = try audit(app, for: .all)
        try firstRowOpensItsSong(app, restingAt: regularFrame.minY, "the first row takes a tap")
        app.terminate()

        let large = launch(player: "fixture-riv-frozen", contentSize: Self.ax5)
        let settledLarge = try waitForRows(large)
        try growsAtTheLargestTextSize(
            large, settled: settledLarge, regularHeight: regularHeight, baseline: baseline, pending: pending
        )
    }

    /// The AX5 half of the rows journey, on the page relaunched at AX5.
    ///
    /// - Parameters:
    ///   - app: Rival Detail launched at AX5, its rows shown.
    ///   - settled: Its settled snapshot (`waitForRows`).
    ///   - regularHeight: The first row's height at the default size.
    ///   - baseline: Text heights at the default size.
    ///   - pending: The default-size audit's flags still to grow.
    @MainActor
    private func growsAtTheLargestTextSize(
        _ app: XCUIApplication, settled: any XCUIElementSnapshot, regularHeight: CGFloat,
        baseline: [String: CGFloat], pending: [Growth]
    ) throws {
        try resolveGrowth(pending, at: try textHeights(in: settled), from: baseline, in: settled)
        let window = try windowFrame(in: settled)
        let row = try XCTUnwrap(firstRowFrame(in: settled))
        let restingTop = row.minY
        XCTAssertGreaterThan(
            row.height, regularHeight * 1.35, "the row grows with its text: \(regularHeight) → \(row.height)"
        )
        XCTAssertGreaterThanOrEqual(row.minX, window.minX - 0.5)
        XCTAssertLessThanOrEqual(row.maxX, window.maxX + 0.5)
        let found = rows(readingOrder(of: settled))
        XCTAssertTrue(Set(found.map(\.label)).isSubset(of: Self.rowNames), "AX5 rows keep their names: \(found.map(\.label))")
        for target in found {
            XCTAssertGreaterThanOrEqual(target.frame.height, 44 - 0.5, "\(target.label) target height")
        }

        record(app, name: "rival-detail-frozen-a11y-ax5")
        try audit(app, for: [.dynamicType, .textClipped, .hitRegion], baseline: baseline)
        try firstRowOpensItsSong(app, restingAt: restingTop, "the AX5 row takes a tap")
    }

    // MARK: - No snapshot: auto-retry state

    /// Without `/rivals/all` samples the page keeps the freeze's retry state: heading
    /// "Scores are updating", then the countdown sentence, then a 44 pt "Retry Now" that takes
    /// a tap, at the default and the largest text size; the page passes the full audit.
    @MainActor
    func testFrozenRivalDetailWithoutSnapshotOffersRetry() throws {
        continueAfterFailure = false
        var retryHeights: [CGFloat] = []
        var baseline: [String: CGFloat] = [:]
        var pending: [Growth] = []
        for contentSize in [nil, Self.ax5] {
            let app = launch(player: "fixture-riv-503", contentSize: contentSize)
            // The first waits after launch poll retried snapshots, not live queries (#690, #698).
            let ids = ["fst.service-status.title", "fst.service-status.countdown", "fst.service-status.retry"]
            let waits: [(String, TimeInterval, String)] = [
                (ids[0], 30, "the retry state shows"), (ids[1], 10, "the freeze counts down"), (ids[2], 10, "Retry Now shows"),
            ]
            for (id, budget, message) in waits {
                XCTAssertTrue(FestivalApp.waitForElement(id, in: app, timeout: FestivalApp.budget(budget)), message)
            }
            let shown = try tree(app)
            let title = try XCTUnwrap(FestivalApp.node(ids[0], in: shown))
            XCTAssertEqual(title.elementType, .staticText)
            XCTAssertEqual(title.label, "Scores are updating")
            let countdown = try XCTUnwrap(FestivalApp.node(ids[1], in: shown))
            XCTAssertEqual(countdown.elementType, .staticText)
            XCTAssertTrue(
                countdown.label.hasPrefix("Trying again automatically in "), "countdown reads as a sentence: \(countdown.label)"
            )
            let retryNode = try XCTUnwrap(FestivalApp.node(ids[2], in: shown))
            XCTAssertEqual(retryNode.elementType, .button)
            let heights = try textHeights(in: shown)
            XCTAssertEqual(retryNode.label, "Retry Now")
            XCTAssertGreaterThanOrEqual(retryNode.frame.height, 44 - 0.5, "Retry Now target height")
            XCTAssertGreaterThanOrEqual(retryNode.frame.width, 44, "Retry Now target width")
            // At AX5 the state is taller than the screen: Retry Now must scroll clear of the bars.
            try revealRetry(app, "Retry Now")

            let nodes = try readingOrder(app)
            let order = ids.compactMap { id in nodes.firstIndex { $0.identifier == id } }
            XCTAssertEqual(order.count, 3)
            XCTAssertEqual(order, order.sorted(), "heading → countdown → Retry Now")
            XCTAssertFalse(nodes.contains { $0.label.contains(", you rank ") }, "no rows without a snapshot")
            retryHeights.append(try XCTUnwrap(nodes.first { $0.identifier == ids[2] }).frame.height)

            record(app, name: "rival-detail-frozen-retry-a11y-\(contentSize == nil ? "default" : "ax5")")
            if contentSize == nil {
                baseline = heights
                pending = try audit(app, for: .all)
            } else {
                try resolveGrowth(pending, at: heights, from: baseline, in: shown)
                try audit(app, for: [.dynamicType, .textClipped, .hitRegion], baseline: baseline)
            }
            try retryNowTakesATap(app, "Retry Now takes a tap")
            app.terminate()
        }
        XCTAssertGreaterThan(retryHeights[1], retryHeights[0], "Retry Now grows with its text: \(retryHeights)")
    }
}
