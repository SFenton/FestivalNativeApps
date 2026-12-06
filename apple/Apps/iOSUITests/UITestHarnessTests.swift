import XCTest

/// The journeys' shared harness logic, checked without launching the app: how a timed-out
/// audit is split into smaller ones, and which elements count as Quick Links rows (#686).
final class UITestHarnessTests: XCTestCase {
    // MARK: - Audit passes

    /// A set of named types splits into one audit per type, in XCTest's order, covering
    /// exactly the original set.
    func testAuditPassesSplitNamedTypesOnePerType() {
        let types: XCUIAccessibilityAuditType = [.contrast, .dynamicType, .textClipped, .hitRegion, .sufficientElementDescription]
        let passes = SongsUITestSupport.auditPasses(types)
        XCTAssertEqual(
            passes.map(\.rawValue),
            [.contrast, .hitRegion, .sufficientElementDescription, .dynamicType, .textClipped]
                .map { (type: XCUIAccessibilityAuditType) in type.rawValue }
        )
        let union = passes.reduce(into: XCUIAccessibilityAuditType()) { $0.formUnion($1) }
        XCTAssertEqual(union, types)
    }

    /// `.all` keeps its spare bits, so it stays one audit rather than losing any type.
    func testAuditPassesKeepAllWhole() {
        XCTAssertEqual(SongsUITestSupport.auditPasses(.all).map(\.rawValue), [XCUIAccessibilityAuditType.all.rawValue])
    }

    /// A single type is one audit of that type.
    func testAuditPassesKeepASingleType() {
        XCTAssertEqual(
            SongsUITestSupport.auditPasses(.contrast).map(\.rawValue), [XCUIAccessibilityAuditType.contrast.rawValue]
        )
    }

    /// Every type XCTest names on iOS is known, so none is dropped by a split.
    func testEveryNamedAuditTypeIsKnown() {
        let named: [XCUIAccessibilityAuditType] = [
            .contrast, .elementDetection, .hitRegion, .sufficientElementDescription,
            .dynamicType, .textClipped, .trait,
        ]
        for type in named {
            XCTAssertEqual(SongsUITestSupport.auditPasses(type).map(\.rawValue), [type.rawValue], "\(type.rawValue)")
        }
    }

    /// The audit retry treats only XCTest's two deadline errors as timeouts.
    func testOnlyDeadlineErrorsAreAuditTimeouts() {
        XCTAssertTrue(SongsUITestSupport.isAuditTimeout(NSError(domain: "com.apple.xcode.xctest.accessibilityAudit", code: -56)))
        XCTAssertTrue(SongsUITestSupport.isAuditTimeout(NSError(domain: "com.apple.dt.XCTest.XCTFuture", code: 1000)))
        XCTAssertFalse(SongsUITestSupport.isAuditTimeout(NSError(domain: "com.apple.xcode.xctest.accessibilityAudit", code: -1)))
        XCTAssertFalse(SongsUITestSupport.isAuditTimeout(NSError(domain: NSCocoaErrorDomain, code: -56)))
    }

    // MARK: - Quick Links rows

    /// A row is a button or menu key with a Quick Links identifier, or an unidentified row of
    /// either type that reads a known section's title (iOS 27 menus, R6); nothing else matches.
    func testQuickLinkRowMatchesIdentifierOrSpokenTitle() {
        let labels: Set<String> = ["Accessibility", "Item Shop"]
        func isRow(_ type: XCUIElement.ElementType, _ id: String, _ label: String) -> Bool {
            FestivalApp.isQuickLinkRow(elementType: type, identifier: id, label: label, labels: labels)
        }
        XCTAssertTrue(isRow(.button, "fst.quick-links.item.accessibility", "Accessibility"))
        XCTAssertTrue(isRow(.key, "fst.quick-links.item.accessibility", "Accessibility"))
        XCTAssertTrue(isRow(.button, "fst.quick-links.item.version", "Festival Score Tracker Version"))
        XCTAssertTrue(isRow(.button, "", "Item Shop"))
        XCTAssertTrue(isRow(.key, "", "Item Shop"))
        XCTAssertFalse(isRow(.button, "", "Licenses"), "an unidentified button with an unknown title")
        XCTAssertFalse(isRow(.key, "", "Licenses"), "an unidentified key with an unknown title")
        XCTAssertFalse(isRow(.button, "fst.settings.item-shop", "Item Shop"), "another identified button")
        XCTAssertFalse(isRow(.staticText, "fst.quick-links.item.accessibility", "Accessibility"), "not a row control")
        XCTAssertFalse(isRow(.staticText, "", "Accessibility"), "a heading reading a section's title")
    }

    // MARK: - Snapshot waits

    /// The element wait finds an identifier anywhere in a snapshot, the root included, and
    /// nothing else (#690).
    @MainActor
    func testSnapshotContainsMatchesAnyNodeByIdentifier() {
        let tree = FakeSnapshot("app", [
            FakeSnapshot("fst.songs.list", [FakeSnapshot("fst.songs.row.fixture-pulse")]),
            FakeSnapshot(""),
        ])
        XCTAssertTrue(FestivalApp.contains("app", in: tree))
        XCTAssertTrue(FestivalApp.contains("fst.songs.list", in: tree))
        XCTAssertTrue(FestivalApp.contains("fst.songs.row.fixture-pulse", in: tree))
        XCTAssertFalse(FestivalApp.contains("fst.song-detail.intensity", in: tree))
        XCTAssertFalse(FestivalApp.contains("fst.songs", in: tree), "a prefix is not a match")
    }

    /// The node lookup returns the first depth-first match, so a row read from a snapshot
    /// is the same row a live `firstMatch` would find (#693).
    @MainActor
    func testSnapshotNodeReturnsTheFirstDepthFirstMatch() {
        let first = FakeSnapshot("fst.history.row.0")
        let later = FakeSnapshot("fst.history.row.0")
        let tree = FakeSnapshot("app", [
            FakeSnapshot("fst.history.list", [FakeSnapshot("fst.history.header"), first]),
            later,
        ])
        XCTAssertTrue(FestivalApp.node("fst.history.row.0", in: tree) === first)
        XCTAssertTrue(FestivalApp.node("app", in: tree) === tree)
        XCTAssertNil(FestivalApp.node("fst.history.row", in: tree), "a prefix is not a match")
        XCTAssertNil(FestivalApp.node("fst.history.row.1", in: tree))
    }

    /// The split's trailing pane is read from one snapshot: its container when listed;
    /// otherwise, only where asked (iOS 27.1 on iPhone Duo), the navigation bar right of
    /// the window's middle in its top half; a closed split is nil (#703).
    @MainActor
    func testTrailingPaneIsReadFromASnapshot() {
        let window = CGRect(x: 0, y: 0, width: 1210, height: 834)
        let open = FakeSnapshot("app", frame: window, [
            FakeSnapshot("", frame: window, type: .window, [
                FakeSnapshot("fst.split.trailing", frame: CGRect(x: 605, y: 0, width: 605, height: 834)),
            ]),
        ])
        XCTAssertEqual(SplitBandUITestSupport.trailingPane(in: open), CGRect(x: 605, y: 0, width: 605, height: 834))

        let barsOnly = FakeSnapshot("app", frame: window, [
            FakeSnapshot("", frame: window, type: .window, [
                FakeSnapshot("Rivals", frame: CGRect(x: 0, y: 24, width: 600, height: 50), type: .navigationBar),
                FakeSnapshot("Rival", frame: CGRect(x: 610, y: 24, width: 600, height: 50), type: .navigationBar),
                FakeSnapshot("Toolbar", frame: CGRect(x: 610, y: 760, width: 600, height: 50), type: .navigationBar),
            ]),
        ])
        XCTAssertNil(SplitBandUITestSupport.trailingPane(in: barsOnly), "no fallback unless asked")
        XCTAssertEqual(SplitBandUITestSupport.trailingPane(in: barsOnly, navigationBarFallback: true),
                       CGRect(x: 610, y: 0, width: 600, height: 834))

        let closed = FakeSnapshot("app", frame: window, [
            FakeSnapshot("", frame: window, type: .window, [
                FakeSnapshot("Rivals", frame: CGRect(x: 0, y: 24, width: 1210, height: 50), type: .navigationBar),
            ]),
        ])
        XCTAssertNil(SplitBandUITestSupport.trailingPane(in: closed, navigationBarFallback: true))
    }

    // MARK: - Contrast floor

    /// The contrast floor's resting-page signature ignores a ticking countdown's label and
    /// width, so the floor stops on a page that no longer scrolls, but still sees a drag
    /// that moved the page (#698).
    func testFloorSignatureIgnoresATickingCountdownButNotAScroll() {
        typealias Text = (identifier: String, label: String, frame: CGRect)
        func page(_ seconds: Int, width: CGFloat, offset: CGFloat = 0) -> [Text] {
            [
                ("fst.service-status.title", "Scores are updating", CGRect(x: 314, y: 586 - offset, width: 205, height: 26)),
                ("fst.service-status.countdown", "Trying again automatically in \(seconds) seconds",
                 CGRect(x: 417 - width / 2, y: 665 - offset, width: width, height: 20)),
                ("", "Fixture Riv", CGRect(x: 20, y: 120 - offset, width: 90, height: 20)),
            ]
        }
        let signature = RivalDetailFrozenAccessibilityJourneyTests.floorSignature
        XCTAssertEqual(signature(page(41, width: 150.5)), signature(page(40, width: 148)), "a tick is the same page")
        XCTAssertNotEqual(signature(page(41, width: 150.5)), signature(page(40, width: 148, offset: 300)), "a scroll is not")
        XCTAssertNotEqual(
            signature(page(41, width: 150.5)),
            signature(page(41, width: 150.5).map { ($0.identifier, $0.label, $0.frame.insetBy(dx: 0, dy: -10)) }),
            "a text that grew taller is not"
        )
    }

    // MARK: - Switch taps

    /// The bare-track point sits `switchBareTrackInset` in from the end the thumb has left,
    /// on the inner switch when there is one, else on a track ending at the row's trailing
    /// edge; live and snapshot switch taps share it (#659, #694).
    func testBareTrackPointAvoidsTheThumb() {
        let row = CGRect(x: 24, y: 324, width: 358, height: 52)
        let inner = CGRect(x: 301, y: 336, width: 63, height: 28)
        func point(_ inner: CGRect?, on: Bool, in row: CGRect = row) -> [CGFloat] {
            let point = SongsUITestSupport.bareTrackPoint(row: row, inner: inner, isOn: on)
            return [point.x, point.y].map { ($0 * 100).rounded() / 100 }
        }
        XCTAssertEqual(point(inner, on: true), [313, 350])
        XCTAssertEqual(point(inner, on: false), [352, 350])
        XCTAssertEqual(point(nil, on: true), [331, 350])
        XCTAssertEqual(point(nil, on: false), [370, 350])
        XCTAssertEqual(point(row, on: false), [370, 350], "a switch reporting itself as its inner switch uses the row")
        XCTAssertEqual(point(nil, on: true, in: CGRect(x: 0, y: 0, width: 63, height: 28)), [31.5, 14],
                       "never left of a narrow switch's middle")
    }
}

/// A hand-built accessibility snapshot node: its identifier, frame, type and children.
private final class FakeSnapshot: NSObject, XCUIElementSnapshot {
    let identifier: String
    let children: [any XCUIElementSnapshot]
    let frame: CGRect
    let value: Any? = nil
    let title = ""
    let label = ""
    let elementType: XCUIElement.ElementType
    let isEnabled = true
    let horizontalSizeClass: XCUIElement.SizeClass = .unspecified
    let verticalSizeClass: XCUIElement.SizeClass = .unspecified
    let placeholderValue: String? = nil
    let isSelected = false
    let hasFocus = false
    var dictionaryRepresentation: [XCUIElement.AttributeName: Any] { [:] }

    init(_ identifier: String, frame: CGRect = .zero, type: XCUIElement.ElementType = .other,
         _ children: [FakeSnapshot] = []) {
        self.identifier = identifier
        self.frame = frame
        self.elementType = type
        self.children = children
    }
}
