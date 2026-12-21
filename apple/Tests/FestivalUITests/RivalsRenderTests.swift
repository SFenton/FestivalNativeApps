#if os(macOS)
import AppKit
import Foundation
import Testing
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Fixture session

/// Only the nine per-instrument visibility keys `VisibleInstrumentsReader` reads.
private let allInstrumentKeys = [
    "fst.settings.showLead", "fst.settings.showBass", "fst.settings.showDrums",
    "fst.settings.showVocals", "fst.settings.showProLead", "fst.settings.showProBass",
    "fst.settings.showKaraoke", "fst.settings.showProCymbals", "fst.settings.showProDrums",
]

/// Build a fixture session against the real loopback `tools/mock_service.py`
/// process (see `RivalsMockService.swift` for why Rivals hosted tests can't use
/// an in-memory `HTTPTransport` actor like every other domain's), with a stored
/// selected player and explicit instrument visibility.
///
/// - Parameters:
///   - accountId: Selected (viewing) player id; a `-empty`/`-503` suffix selects
///     the mock's empty/unavailable Rivals scenario (see `mock_service.py`).
///   - visible: Instruments to enable; every other one of the nine is disabled.
/// - Returns: A ready session plus its private `UserDefaults` suite to clean up.
@MainActor
private func rivalsFixtureSession(
    accountId: String, displayName: String = "Fixture Viewer",
    visible: Set<String> = ["fst.settings.showLead"]
) async throws -> (session: FestivalSession, storage: UserDefaults, suite: String) {
    let baseURL = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: baseURL, transport: URLSessionHTTPTransport())
    let suite = "fst.tests.rivals.\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suite))
    let identity: [String: String] = ["accountId": accountId, "displayName": displayName]
    storage.set(try JSONSerialization.data(withJSONObject: identity), forKey: SelectedPlayerIdentity.storageKey)
    for key in allInstrumentKeys { storage.set(visible.contains(key), forKey: key) }
    let session = FestivalSession(factory: { client }, selectionStorage: storage)
    return (session, storage, suite)
}

/// A session with no stored selection at all.
@MainActor
private func anonymousRivalsSession() async throws -> FestivalSession {
    let baseURL = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: baseURL, transport: URLSessionHTTPTransport())
    return FestivalSession(factory: { client })
}

/// Lead + Bass: both a "Common Rivals" (2+ instruments) and a within-group Combo
/// (`RivalCombo.comboId(for: [.lead, .bass]) == "03"`) section should render.
private let leadAndBass: Set<String> = ["fst.settings.showLead", "fst.settings.showBass"]

/// A rival id `tools/mock_service.py`'s detail routes accept (`[A-Za-z0-9]+`).
///
/// A hyphenated id such as `fixture-player-1` never matches those routes, so the
/// mock answers 404 and the client's documented 404-as-empty mapping renders
/// "No Shared Songs" whatever scenario the test meant to exercise.
private let routableRivalId = "f1c749eb07c32578cfa3e59ec38c03a8"

// MARK: - RivalsScreen: no profile / loading / empty instruments


/// Captured before the per-instrument `.task` loads settle: every section's
/// initial `@State` is `.loading`.


// MARK: - RivalsScreen: loaded song tab (Common + Combo + per-instrument)


/// Switch to the Leaderboard tab via the real `NSSegmentedControl` (mirrors
/// `ProfileSelectionSheetRenderTests`'s scope-picker pattern) and confirm rows load.

/// #41: "View All Rivals" draws exactly the shared ``PurpleActionLabel`` that
/// "View Full Leaderboard" uses (no extra row chrome from the link).

/// #321: a Rival Detail category's "View All" is the same shared purple button
/// (``PurpleActionLink`` → ``PurpleActionLabel``), not a plain white "See All" row.

/// A 503 (matching the live service's scrape-window freeze) shows each section's
/// own inline `RivalsSectionError`, not a full-screen takeover.

/// With 2+ visible instruments, a 503 fails the Common Rivals and Combo
/// sections' own loads too (not just the per-instrument sections).

/// An empty per-instrument scenario hides the Common Rivals/Combo sections
/// entirely. Per-instrument sections are skipped when empty too
/// (`.agents/pages/rivals/ios.md`), so only the Song/Leaderboard picker remains.

@MainActor
private func rivalsSegmentedControls(in view: NSView) -> [NSSegmentedControl] {
    let current = (view as? NSSegmentedControl).map { [$0] } ?? []
    return current + view.subviews.flatMap { rivalsSegmentedControls(in: $0) }
}

// MARK: - AllRivalsScreen





/// The page title leads the list once (#557): one heading named only by the title (the
/// instrument icon is hidden from VoiceOver), above the first rival and inside the
/// window, with no repeated section title on the card. Text scaling needs a device:
/// `RivalsJourneyTests.testAllRivalsTitleLeadsTheListAndPinsAfterScroll` covers AX5.

// MARK: - Rival page titles (#604)

/// A Rival page under test: Rival Detail opened from a scope, or a Rivalry section.
enum RivalTitlePage: Sendable, CustomTestStringConvertible {
    case detail(rivalId: String, name: String, scope: RivalScope?)
    case rivalry(mode: String)

    var testDescription: String {
        switch self {
        case let .detail(_, _, scope): "detail \(String(describing: scope))"
        case let .rivalry(mode): "rivalry \(mode)"
        }
    }
}

/// Rival Detail is titled with the rival's name over the list it came from ("Lead
/// Rivals" led by the decorative chart icon, or "Rivals"), and Rivalry with the section
/// over the rival's name (owner, #604; page-tools-and-nav-chrome R23). Each title is
/// one heading, read title then subtitle, first in the page and inside the window;
/// the icon adds nothing to the spoken name, and the bar shows no copy while the title
/// is in view. Rivalry's one card repeats no title (section-headers R11).
@MainActor
@Test(arguments: [
    (RivalTitlePage.detail(rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", name: "Fixture Rival Golf",
                           scope: .song(instruments: ["Solo_Guitar"])),
     "Fixture Rival Golf, Lead Rivals", "Closest Battles"),
    (RivalTitlePage.detail(rivalId: "f1c71052e0052ae7143f3b3c750f2f49", name: "Fixture Rival Bravo",
                           scope: .leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore)),
     "Fixture Rival Bravo, Lead Rivals", "Closest Battles"),
    (RivalTitlePage.detail(rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", name: "Fixture Rival Golf",
                           scope: .combo(token: "03", instruments: ["Solo_Guitar", "Solo_Bass"])),
     "Fixture Rival Golf, Rivals", "Closest Battles"),
    (RivalTitlePage.rivalry(mode: "closest_battles"), "Closest Battles, Fixture Rival Golf", "Fixture Drift"),
])
func rivalPageTitleIsOneHeadingNamingTheRivalAndTheSection(
    page: RivalTitlePage, label: String, _ content: String
) {
    switch page {
    case let .detail(_, name, scope):
        #expect("\(name), \(RivalDetailScreen.subtitle(for: scope))" == label)
    case let .rivalry(mode):
        #expect("\(RivalryScreen.title(for: mode)), \(RivalryScreen.subtitle(rivalName: "Fixture Rival Golf"))" == label)
    }
}

/// Role and label of every realized accessibility element under `host`, in tree order.
@MainActor
private func rivalsAccessibilityNodes(in host: NSView) -> [(role: String, label: String)] {
    var nodes: [(role: String, label: String)] = []
    var seen = Set<ObjectIdentifier>()
    func walk(_ node: Any, depth: Int) {
        guard depth < 80, let object = node as? NSObject, seen.insert(ObjectIdentifier(object)).inserted else {
            return
        }
        let role = nativeHostedAccessibilityString(object, "accessibilityRole")
        if !role.isEmpty {
            nodes.append((role, nativeHostedAccessibilityString(object, "accessibilityLabel")))
        }
        if object.responds(to: NSSelectorFromString("accessibilityChildren")),
           let children = object.value(forKey: "accessibilityChildren") as? [Any] {
            for child in children { walk(child, depth: depth + 1) }
        }
        if let view = object as? NSView {
            for subview in view.subviews { walk(subview, depth: depth + 1) }
        }
    }
    walk(host, depth: 0)
    return nodes
}

// MARK: - RivalDetailScreen: categorization


/// An unresolvable scope (every named instrument raw value is unknown) shows
/// "Unknown Category" rather than an empty or loading board.


/// iPhone Duo Rivals pane (#321): the pane header's "View All" link and each category
/// card's purple "View All" keep their own identifiers. The pane and card containers
/// carry identifiers too, so without `.accessibilityElement(children: .contain)` those
/// would shadow every descendant's (see `LeaderboardsJourneyTests`).


/// A `nil` scope (deep link, cold `DebugLaunchRoute`, or `FindRivalSheet`'s
/// arbitrary search result) reads the web's Settings scopes with
/// `allowLiveFallback=true` (`RivalDetailScopes.settingsScopes`; Lead + Bass → `03`).

/// A `.leaderboard` scope's normal (200) path, complementing the unavailable
/// case below with `leaderboardRivalDetail`'s success branch.


// MARK: - RivalryScreen: full category list, delta-magnitude ordering

/// `closest_battles` sorts by `|rankDelta|` ascending, mirroring
/// `RivalCategorization.categorize` (native `categorizeRivalSongs`); the demo
/// fixture's ties (`rankDelta == 0`) sort first.


// MARK: - Quick Links only where Rivals pages have sections (#545)

/// Host a Rivals page as a pushed page of an iPhone tab, registering its tools in
/// `registry` the way `FestivalTabStack` does.
///
/// - Parameters:
///   - page: The page.
///   - registry: The floating page tools' registry.
///   - storage: The fixture session's settings.
///   - height: Host height.
/// - Returns: The host and its window (close it when done).

/// Rivalry is one list of songs, so it offers no Quick Links (owner, #545; pattern
/// `quick-links` R3). VoiceOver reads the songs in drawn order, each named with both
/// ranks, with no "Quick Links" rotor; the iPhone floating page tools read only View Profile
/// (Notifications is in the header's account pill, #632), as a named full 44 pt button (HIG Buttons: "the hit region is at
/// least 44x44 pt"), with no Quick Links entry point.

/// Rival Detail keeps Quick Links: its entries are the category cards, not songs
/// (#545 leaves sectioned Rivals pages alone). View Profile comes first, Quick Links
/// last, and the rotor reads the categories in page order.

/// Songs used by `rival-detail-demo.json`, mirrored here (rather than decoding the
/// fixture again) purely to assert the ordering claim above independently of the view.
private let rivalDetailDemoSongs: [RivalSongComparison] = [
    rivalSong(id: "fixture-pulse", delta: 1),
    rivalSong(id: "fixture-orbit", delta: -20),
    rivalSong(id: "fixture-echo", delta: 40),
    rivalSong(id: "fixture-drift", delta: 0),
]

private func rivalSong(id: String, delta: Int) -> RivalSongComparison {
    let json = """
    {"songId":"\(id)","title":null,"artist":null,"instrument":"Solo_Guitar",
     "userInstrument":null,"rivalInstrument":null,
     "userRank":1,"rivalRank":1,"rankDelta":\(delta),"userScore":100,"rivalScore":90}
    """
    return try! JSONDecoder().decode(RivalSongComparison.self, from: Data(json.utf8))
}

// MARK: - FindRivalSheet: search states

@MainActor
private func rivalsTextFields(in view: NSView) -> [NSTextField] {
    let current = (view as? NSTextField).map { [$0] } ?? []
    return current + view.subviews.flatMap { rivalsTextFields(in: $0) }
}

@MainActor
private func typeIntoFindRival(_ text: String, host: NSView) throws {
    let field = try #require(rivalsTextFields(in: host).first)
    field.stringValue = text
    field.delegate?.controlTextDidChange?(
        Notification(name: NSControl.textDidChangeNotification, object: field)
    )
    field.sendAction(field.action, to: field.target)
}




/// Clearing back to an empty query resets to `.enterQuery` without a stale
/// results list lingering (`.onChange(of: query)`).

#endif
