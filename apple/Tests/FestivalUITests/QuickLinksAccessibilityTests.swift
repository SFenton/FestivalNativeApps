#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

// Accessibility of Quick Links' page order (#11, tests backfilled by #392).
//
// #11 made every chooser list sections in the page's top-to-bottom order and kept
// nested sections (Profile's per-instrument Rank History and Percentiles) after their
// parent. VoiceOver reaches the same list two ways: the page's "Quick Links" rotor and
// the chooser's rows. These hosted tests read both from the real accessibility tree:
// rotor names in page order, nested rows spoken with their instrument,
// the active row's selected state, the entry point's name and value, and rows that wrap
// rather than clip at large text. iPhone sheet hit size and AX5 rows on device:
// `QuickLinksOrderJourneyTests.testQuickLinksSheetIsAccessible*` (simulator).
// `QuickLinksAccessibilityTests` below (#389, for #6) pins the chooser and entry point
// on a flat section list.

// MARK: - Helpers

/// The spoken names of the first custom rotor named `title` under `host`, stepping it
/// forward the way VoiceOver does. (The hosted rotor resolves its target elements
/// lazily, so only the names are readable here.)
///
/// - Parameters:
///   - title: The rotor's name ("Quick Links").
///   - host: The hosting view (call `nativeHostedEnableAccessibility()` first).
/// - Returns: The entries' names in rotor order; empty when no such rotor exists.
@MainActor
func hostedRotorEntries(named title: String, in host: NSView) -> [String] {
    var seen = Set<ObjectIdentifier>()
    func read(_ object: NSObject, _ key: String) -> Any? {
        object.responds(to: NSSelectorFromString(key)) ? object.value(forKey: key) : nil
    }
    func find(_ node: Any, depth: Int) -> NSAccessibilityCustomRotor? {
        guard depth < 80, let object = node as? NSObject,
              seen.insert(ObjectIdentifier(object)).inserted else { return nil }
        if let rotor = (read(object, "accessibilityCustomRotors") as? [NSAccessibilityCustomRotor])?
            .first(where: { $0.label == title }) {
            return rotor
        }
        for child in (read(object, "accessibilityChildren") as? [Any]) ?? [] {
            if let rotor = find(child, depth: depth + 1) { return rotor }
        }
        if let view = object as? NSView {
            for subview in view.subviews {
                if let rotor = find(subview, depth: depth + 1) { return rotor }
            }
        }
        return nil
    }
    guard let rotor = find(host, depth: 0), let search = rotor.itemSearchDelegate else { return [] }
    var entries: [String] = []
    var current: NSAccessibilityCustomRotor.ItemResult?
    for _ in 0..<64 {
        let parameters = NSAccessibilityCustomRotor.SearchParameters()
        parameters.currentItem = current
        parameters.searchDirection = .next
        guard let next = search.rotor(rotor, resultFor: parameters) else { break }
        let target = next.targetElement as? NSObject
        let label = next.customLabel.flatMap { $0.isEmpty ? nil : $0 }
            ?? (target.flatMap { read($0, "accessibilityLabel") } as? String) ?? ""
        entries.append(label)
        current = next
    }
    return entries
}

/// Wait until the page's "Quick Links" rotor lists `expected` (spoken names), then
/// return what it lists.
///
/// - Parameters:
///   - host: The page's hosting view.
///   - expected: Spoken section names in page order.
///   - sourceLocation: Where a timeout is reported.
/// - Returns: The rotor's spoken names once they match, or the last read after a timeout.

/// A Profile-shaped page: Global Statistics, Lead containing its Rank History and
/// Percentiles (spoken with the instrument, as `PlayerProfileCharts` and
/// `PlayerPercentileTable` declare them), Bass, then Bands.

private let nestedIDs = [
    "global", "instrument:Solo_Guitar", "rank-history:Solo_Guitar", "percentiles:Solo_Guitar",
    "instrument:Solo_Bass", "bands",
]
private let nestedSpoken = [
    "Global Statistics", "Lead", "Lead Rank History", "Lead Percentiles", "Bass", "Bands",
]

/// Host ``NestedQuickLinksPage`` and wait for its sections to be discovered.

// MARK: - Rotor: nested sections in page order

/// VoiceOver's "Quick Links" rotor steps through the sections top to bottom, nested
/// sections right after their parent and spoken with it (#11: a plain `.preference`
/// dropped the nested entries).

// MARK: - Chooser: names, order and selected state

/// The iPhone accessory sheet lists the same sections in the same order. Each row is a
/// button named by its spoken title (no indent figure spaces, nested rows say their
/// instrument), and only the active section's row is selected, following a jump into
/// a nested section.

/// The entry point is named "Quick Links", hints what it does and reports the active
/// section, including a nested one, as its value.

/// The row's title text itself reads the spoken title: iOS 27 menus (the Duo and iPad
/// chooser) read only a row's title text and drop the row's own label, so a nested row
/// must say its instrument there, without the indent's figure spaces (#626).

// MARK: - Text scaling

/// A nested row's label wraps rather than clipping when it does not fit on one line.
/// macOS does not scale fonts with Dynamic Type, so a column narrower than one line
/// stands in for the iPhone sheet at AX5 (same approach as
/// `rankingsRowsFitANarrowColumnAtAccessibilitySizes`); the device check is
/// `QuickLinksOrderJourneyTests.testQuickLinksSheetIsAccessibleAtAX5`.

// MARK: - Real pages (#11: Song Detail, Compete, Profile)

private let realPageInstrumentKeys = [
    "fst.settings.showLead", "fst.settings.showBass", "fst.settings.showDrums",
    "fst.settings.showVocals", "fst.settings.showProLead", "fst.settings.showProBass",
    "fst.settings.showKaraoke", "fst.settings.showProCymbals", "fst.settings.showProDrums",
]

/// A session over the loopback fixture service with `accountId` selected and only
/// `visible` instruments shown.
@MainActor
private func quickLinksFixtureSession(
    accountId: String, displayName: String, visible: Set<String>
) async throws -> (session: FestivalSession, storage: UserDefaults, suite: String) {
    let baseURL = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: baseURL, transport: URLSessionHTTPTransport())
    let suite = "fst.tests.quick-links-a11y.\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suite))
    let identity: [String: String] = ["accountId": accountId, "displayName": displayName]
    storage.set(try JSONSerialization.data(withJSONObject: identity), forKey: SelectedPlayerIdentity.storageKey)
    for key in realPageInstrumentKeys { storage.set(visible.contains(key), forKey: key) }
    return (FestivalSession(factory: { client }, selectionStorage: storage), storage, suite)
}

/// Host a real page in a `NavigationStack` with the session's settings.

/// Compete's rotor: Leaderboards, then Rivals (one of the pages #11 reported).

/// Song Detail's rotor with a selected player's history: Intensity, Score History,
/// each visible charted instrument, then the band sizes (one of the pages #11 reported;
/// #11 also made Score History appear exactly when the page draws it).

/// Profile's rotor: Global Statistics, Lead followed by its nested Rank History and
/// Percentiles (spoken with the instrument), the other visible instrument, then Bands:
/// the nested entries #11 restored.

// MARK: - Chooser and entry point (#389, for #6)

// MARK: - Fixtures

/// A page's Quick Links in page order: a top-level system section, an instrument, a
/// nested section with a fuller spoken name, and a last section.
private let quickLinksA11ySections = [
    QuickLinkSection(id: "app-settings", title: "App Settings", icon: .system("gearshape.fill")),
    QuickLinkSection(id: "instrument-Solo_Guitar", title: "Lead", icon: .instrument(.lead)),
    QuickLinkSection(
        id: "rank-history-Solo_Guitar", title: "Rank History", icon: .system("chart.line.uptrend.xyaxis"),
        depth: 1, spokenTitle: "Lead Rank History"
    ),
    QuickLinkSection(id: "reset", title: "Reset", icon: .system("trash")),
]

private let quickLinksItemPrefix = "fst.quick-links.item."

/// A controller offering `sections` with `active` as the current section.
@MainActor
private func quickLinksA11yController(
    _ sections: [QuickLinkSection] = quickLinksA11ySections, active: String? = nil
) -> QuickLinksController {
    let controller = QuickLinksController()
    controller.configure(title: "Quick Links", explicit: sections)
    if let active { controller.jump(to: active) }
    return controller
}

// MARK: - Tests

/// Accessibility of the Quick Links chooser (#389, for #6's fixed menu order).
///
/// #6 made the shared `QuickLinksMenu` list sections in page order wherever it opens
/// (`.menuOrder(.fixed)`); the simulator journeys (`QuickLinksOrderJourneyTests`,
/// `SettingsJourneyTests`, `QuickLinksAccessibilityJourneyTests`) check the system menu
/// and sheet on iPhone. These hosted tests run in `apple-ci` and pin the same contract
/// on the shared views every page uses: the iPhone tab-bar accessory's sheet
/// (`PageToolInlineMenuSheet` built from `QuickLinksMenu.choices()`) reads its rows in
/// page order with section names and the current section selected, and the entry point
/// announces the current section (pattern `quick-links` R2, R6).
@MainActor
@Suite struct QuickLinksAccessibilityTests {
    /// The sheet's choices follow the page's order, carry the row identifiers UI tests and
    /// VoiceOver users rely on, mark only the current section, and jump when picked.
    @Test func quickLinksChoicesKeepPageOrderAndMarkTheCurrentSection() {
        let controller = quickLinksA11yController(active: "instrument-Solo_Guitar")
        #expect(controller.sections.map(\.id) == quickLinksA11ySections.map(\.id))
        #expect(controller.activeSection?.id == "instrument-Solo_Guitar")
        if let last = controller.sections.last { controller.jump(to: last.id) }
        #expect(controller.activeID == "reset")
    }

    /// VoiceOver reads the iPhone sheet's rows in page order, top to bottom as drawn; each
    /// row is a button named after its section (a nested row by its full spoken name, with
    /// no indent padding), only the current section is selected, and the decorative
    /// checkmark is hidden. Each row's button spans the row, so the whole row is the
    /// target (HIG Accessibility, Mobility: "Strive for the platform's recommended minimum
    /// control size", 44x44 pt on iOS; iOS list rows provide the height, the full-width
    /// content shape keeps it).

    /// The entry point is a menu button named "Quick Links" whose value is the current
    /// section and whose hint says what it does; the value follows a jump.

    /// With a single section the entry point is not offered at all, so VoiceOver never
    /// reaches an inert "Quick Links" button (pattern `quick-links` R3).

    /// Rival Detail's chooser gives every category row its own SF Symbol (#605; HIG Menus:
    /// "give every item an icon, or give none of them icons"), each a real system symbol,
    /// while VoiceOver reads only the category names, in page order, as full-width buttons
    /// with no image elements (the symbols are decorative).
}
#endif
