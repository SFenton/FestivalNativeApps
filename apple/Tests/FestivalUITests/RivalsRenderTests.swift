#if os(macOS)
import AppKit
import Foundation
import SwiftUI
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

@MainActor
@Test func rivalsScreenRendersChooseProfileWhenNoPlayerSelected() async throws {
    let session = try await anonymousRivalsSession()
    #expect(session.selectedPlayer == nil)
    let host = nativeHostedView(
        NavigationStack { RivalsScreen(session: session) }
            .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 700)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 700))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: ["No Player Selected", "Choose Profile"])
    _ = try nativeHostedPNG(image, filename: "rivals-no-profile.png", environment: "FST_RIVALS_RENDER_OUT")
    assertRendersContent(host, image: image, containing: ["No Player Selected", "Choose Profile"])
}

/// Captured before the per-instrument `.task` loads settle: every section's
/// initial `@State` is `.loading`.
@MainActor
@Test func rivalsScreenRendersLoadingBeforeSectionsSettle() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(
        accountId: "fixture-riv", visible: leadAndBass
    )
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack { RivalsScreen(session: session) }
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 1400)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 1400))
    defer { window.orderOut(nil) }
    // Capture synchronously, before any `.task` load can resolve (no settle:
    // the loopback fixture answers within one poll).
    host.layoutSubtreeIfNeeded()
    let image = try nativeHostedImage(host)
    _ = try nativeHostedPNG(image, filename: "rivals-loading.png", environment: "FST_RIVALS_RENDER_OUT")
    assertRendersContent(host, image: image, containing: ["Common Rivals", "Loading"])
}

@MainActor
@Test func rivalsScreenRendersNoInstrumentsEnabledState() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(
        accountId: "fixture-riv", visible: []
    )
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack { RivalsScreen(session: session) }
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 500)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 500))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(
        host, untilText: ["Enable at least one instrument in Settings to see rivals."]
    )
    _ = try nativeHostedPNG(image, filename: "rivals-no-instruments.png", environment: "FST_RIVALS_RENDER_OUT")
    assertRendersContent(
        host, image: image, containing: ["Enable at least one instrument in Settings to see rivals."]
    )
}

// MARK: - RivalsScreen: loaded song tab (Common + Combo + per-instrument)

@MainActor
@Test func rivalsScreenRendersSongTabWithCommonAndComboSections() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(
        accountId: "fixture-riv", visible: leadAndBass
    )
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack { RivalsScreen(session: session) }
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 1600)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 1600))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(
        host, untilText: ["Common Rivals", "Combo Rivals", "Fixture Rival Golf"], excluding: ["Loading"]
    )
    _ = try nativeHostedPNG(
        image, filename: "rivals-song-tab-common-combo.png", environment: "FST_RIVALS_RENDER_OUT"
    )
    assertRendersContent(
        host, image: image,
        containing: ["Common Rivals", "Combo Rivals", "Fixture Rival Golf", "songs ahead", "songs behind"],
        notContaining: ["shared"]
    )
    // #41: every loaded section ends with the shared purple "View All Rivals" button.
    let identifiers = nativeHostedAccessibility(host).identifiers
    for id in [
        "fst.rivals.common.view-all", "fst.rivals.combo.view-all",
        "fst.rivals.song.\(Instrument.lead.rawValue).view-all",
        "fst.rivals.song.\(Instrument.bass.rawValue).view-all",
    ] {
        #expect(identifiers.contains(id), "missing \(id)")
    }
}

/// Switch to the Leaderboard tab via the real `NSSegmentedControl` (mirrors
/// `ProfileSelectionSheetRenderTests`'s scope-picker pattern) and confirm rows load.
@MainActor
@Test func rivalsScreenRendersLeaderboardTabRows() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(
        accountId: "fixture-riv", visible: ["fst.settings.showLead"]
    )
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack { RivalsScreen(session: session) }
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 1000)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 1000))
    defer { window.orderOut(nil) }
    try await Task.sleep(for: .milliseconds(900))
    host.layoutSubtreeIfNeeded()
    let picker = try #require(rivalsSegmentedControls(in: host).first)
    #expect(picker.segmentCount == 2)
    picker.selectedSegment = 1
    picker.sendAction(picker.action, to: picker.target)
    let image = try await nativeHostedSettle(
        host, untilText: ["Fixture Rival Bravo", "View All Rivals"], excluding: ["Loading"]
    )
    _ = try nativeHostedPNG(image, filename: "rivals-leaderboard-tab.png", environment: "FST_RIVALS_RENDER_OUT")
    assertRendersContent(
        host, image: image,
        containing: ["Fixture Rival Bravo", "View All Rivals", "songs ahead", "songs behind"],
        notContaining: ["shared"]
    )
    #expect(nativeHostedAccessibility(host).identifiers.contains(
        "fst.rivals.leaderboard.\(Instrument.lead.rawValue).view-all"
    ))
}

/// #41: "View All Rivals" draws exactly the shared ``PurpleActionLabel`` that
/// "View Full Leaderboard" uses (no extra row chrome from the link).
@MainActor
@Test func rivalsViewAllButtonMatchesViewFullLeaderboardStyle() async throws {
    let size = CGSize(width: 360, height: 80)
    func capture(_ content: some View) throws -> CGImage {
        let host = nativeHostedView(
            NavigationStack { content.padding(16) }.preferredColorScheme(.dark), size: size
        )
        return try nativeHostedImage(host)
    }
    let rivals = try capture(RivalsViewAllButton(
        route: .allRivals(scope: .song(instruments: [Instrument.lead.rawValue])),
        identifier: "fst.rivals.song.lead.view-all"
    ))
    let shared = try capture(PurpleActionLabel(title: "View All Rivals"))
    let plainText = try capture(Text("View All Rivals").font(.body.weight(.semibold)))
    #expect(nativeHostedControlPixels(rivals).bright > 0)
    #expect(nativeHostedSignature(rivals) == nativeHostedSignature(shared))
    #expect(nativeHostedSignature(rivals) != nativeHostedSignature(plainText))
}

/// #321: a Rival Detail category's "View All" is the same shared purple button
/// (``PurpleActionLink`` → ``PurpleActionLabel``), not a plain white "See All" row.
@MainActor
@Test func rivalDetailCategoryViewAllMatchesSharedPurpleButton() async throws {
    let size = CGSize(width: 360, height: 80)
    func capture(_ content: some View) throws -> CGImage {
        let host = nativeHostedView(
            NavigationStack { content.padding(16) }.preferredColorScheme(.dark), size: size
        )
        return try nativeHostedImage(host)
    }
    let category = try capture(PurpleActionLink(
        title: "View All",
        route: .rivalry(rivalId: "r", mode: "closest_battles", name: nil, scope: nil),
        identifier: "fst.rival-detail.category.closest_battles.view-all",
        card: "Closest Battles"
    ))
    let shared = try capture(PurpleActionLabel(title: "View All"))
    let plainText = try capture(Text("View All").font(.body.weight(.semibold)))
    #expect(nativeHostedControlPixels(category).bright > 0)
    #expect(nativeHostedSignature(category) == nativeHostedSignature(shared))
    #expect(nativeHostedSignature(category) != nativeHostedSignature(plainText))
}

/// A 503 (matching the live service's scrape-window freeze) shows each section's
/// own inline `RivalsSectionError`, not a full-screen takeover.
@MainActor
@Test func rivalsScreenRendersSectionErrorOnServiceUnavailable() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(
        accountId: "fixture-riv-503", visible: ["fst.settings.showLead"]
    )
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack { RivalsScreen(session: session) }
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 700)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 700))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(
        host, untilText: ["Scores are updating", "Retry Now"], excluding: ["Loading"]
    )
    _ = try nativeHostedPNG(image, filename: "rivals-unavailable.png", environment: "FST_RIVALS_RENDER_OUT")
    assertRendersContent(host, image: image, containing: ["Scores are updating", "Retry Now"])
}

/// With 2+ visible instruments, a 503 fails the Common Rivals and Combo
/// sections' own loads too (not just the per-instrument sections).
@MainActor
@Test func rivalsScreenRendersCommonAndComboSectionErrors() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(
        accountId: "fixture-riv-503", visible: leadAndBass
    )
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack { RivalsScreen(session: session) }
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 900)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 900))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(
        host, untilText: ["Combo Rivals", "Scores are updating"], excluding: ["Loading"]
    )
    _ = try nativeHostedPNG(
        image, filename: "rivals-common-combo-errors.png", environment: "FST_RIVALS_RENDER_OUT"
    )
    assertRendersContent(host, image: image, containing: ["Combo Rivals", "Scores are updating"])
    // Regression for a fixed product bug: `RivalCommonSection.load()` used to
    // read each instrument with `try?`, so when every read 503s it intersected
    // nothing and rendered `EmptyView()` instead of its `.failed` branch. It now
    // propagates the first read's error like every sibling section.
    #expect(nativeHostedAccessibility(host).contains("Common Rivals"))
}

/// An empty per-instrument scenario hides the Common Rivals/Combo sections
/// entirely (`EmptyView()`). Per-instrument sections are skipped when empty too
/// (`.agents/pages/rivals/ios.md`), so only the Song/Leaderboard picker remains.
@MainActor
@Test func rivalsScreenHidesCommonAndComboSectionsWhenEmpty() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(
        accountId: "fixture-riv-empty", visible: leadAndBass
    )
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack { RivalsScreen(session: session) }
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 700)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 700))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: ["Leaderboard"], excluding: ["Loading"])
    _ = try nativeHostedPNG(
        image, filename: "rivals-common-combo-empty.png", environment: "FST_RIVALS_RENDER_OUT"
    )
    assertRendersContent(
        host, image: image, containing: ["Song", "Leaderboard"],
        notContaining: ["Common Rivals", "Combo Rivals", "Loading"]
    )
}

private func rivalsSegmentedControls(in view: NSView) -> [NSSegmentedControl] {
    let current = (view as? NSSegmentedControl).map { [$0] } ?? []
    return current + view.subviews.flatMap { rivalsSegmentedControls(in: $0) }
}

// MARK: - AllRivalsScreen

@MainActor
@Test func allRivalsScreenRendersLoadedSongScopeRows() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack {
            AllRivalsScreen(session: session, scope: .song(instruments: ["Solo_Guitar"]))
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 1000)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 1000))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: ["Lead Rivals", "Fixture Rival Golf"])
    _ = try nativeHostedPNG(image, filename: "all-rivals-loaded.png", environment: "FST_RIVALS_RENDER_OUT")
    assertRendersContent(
        host, image: image,
        containing: ["Lead Rivals", "Fixture Rival Golf", "Ahead", "Behind"],
        notContaining: ["shared"]
    )
}

@MainActor
@Test func allRivalsScreenRendersEmptyState() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv-empty")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack {
            AllRivalsScreen(session: session, scope: .song(instruments: ["Solo_Guitar"]))
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 600)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 600))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: ["No Rivals Yet"])
    _ = try nativeHostedPNG(image, filename: "all-rivals-empty.png", environment: "FST_RIVALS_RENDER_OUT")
    // The shared empty state (issue #377) is sparse text on the page background, like
    // Songs' "No Results"; this guards against a transparent capture.
    assertRendersContent(
        host, image: image, minimumNonBackgroundFraction: 0.002, minimumInkFraction: 0.001,
        containing: ["No Rivals Yet"]
    )
}

@MainActor
@Test func allRivalsScreenRendersUnavailableState() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv-503")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack {
            AllRivalsScreen(session: session, scope: .leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore))
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 600)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 600))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: ["Scores are updating", "Retry Now"])
    _ = try nativeHostedPNG(image, filename: "all-rivals-unavailable.png", environment: "FST_RIVALS_RENDER_OUT")
    assertRendersContent(host, image: image, containing: ["Scores are updating", "Retry Now"])
}

@MainActor
@Test func allRivalsScreenRendersCommonRivalsForMultiInstrumentSongScope() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack {
            AllRivalsScreen(session: session, scope: .song(instruments: ["Solo_Guitar", "Solo_Bass"]))
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 1000)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 1000))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(
        host, untilText: ["Common Rivals", "Fixture Rival Golf"], excluding: ["Loading"]
    )
    _ = try nativeHostedPNG(
        image, filename: "all-rivals-common.png", environment: "FST_RIVALS_RENDER_OUT"
    )
    assertRendersContent(host, image: image, containing: ["Common Rivals", "Fixture Rival Golf"])
}

/// The page title leads the list once (#557): one heading named only by the title (the
/// instrument icon is hidden from VoiceOver), above the first rival and inside the
/// window, with no repeated section title on the card. Text scaling needs a device:
/// `RivalsJourneyTests.testAllRivalsTitleLeadsTheListAndPinsAfterScroll` covers AX5.
@MainActor
@Test(arguments: [
    (RivalScope.song(instruments: ["Solo_Guitar"]), "Lead Rivals", "Fixture Rival Golf"),
    (RivalScope.leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore), "Lead Leaderboard Rivals",
     "Fixture Rival Bravo"),
    (RivalScope.song(instruments: ["Solo_Guitar", "Solo_Bass"]), "Common Rivals", "Fixture Rival Golf"),
    (RivalScope.combo(token: "03", instruments: ["Solo_Guitar", "Solo_Bass"]), "Combo Rivals",
     "Fixture Rival Golf"),
])
func allRivalsTitleIsOneHeadingAboveTheRows(scope: RivalScope, title: String, rival: String) async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv", visible: leadAndBass)
    defer { storage.removePersistentDomain(forName: suite) }
    let size = CGSize(width: 402, height: 1000)
    let host = nativeHostedView(
        NavigationStack { AllRivalsScreen(session: session, scope: scope) }
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: size
    )
    let window = nativeHostedWindow(host, size: size)
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: [title, rival], excluding: ["Loading"])
    let slug = title.lowercased().replacingOccurrences(of: " ", with: "-")
    _ = try nativeHostedPNG(image, filename: "all-rivals-title-\(slug).png", environment: "FST_RIVALS_RENDER_OUT")

    let heading = try #require(nativeHostedAccessibilityElement("fst.all-rivals.title", in: host))
    #expect(nativeHostedAccessibilityString(heading, "accessibilityRole") == "AXHeading")
    #expect(nativeHostedAccessibilityString(heading, "accessibilityLabel") == title,
            "the icon adds nothing to the spoken title")
    let tree = nativeHostedAccessibility(host)
    #expect(!tree.identifiers.contains("fst.all-rivals.pinned-title"), "no bar copy while the title is in view")
    // The title is spoken once, followed by the non-empty direction headings.
    let headings = rivalsAccessibilityNodes(in: host).filter { $0.role == "AXHeading" }
    let directions = scope == .leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore)
        ? ["Behind"] : ["Ahead", "Behind"]
    #expect(headings.map(\.label) == [title] + directions, "headings: \(headings)")

    let titleFrame = try #require(nativeHostedAccessibilityFrame(of: heading, in: host))
    let firstRow = try #require(nativeHostedAccessibilityElement(in: host) {
        nativeHostedAccessibilityString($0, "accessibilityIdentifier").hasPrefix("fst.all-rivals.row.")
    }.flatMap { nativeHostedAccessibilityFrame(of: $0, in: host) })
    #expect(titleFrame.maxY <= firstRow.minY + 0.5, "title \(titleFrame) reads before the rows \(firstRow)")
    #expect(titleFrame.minX >= 0 && titleFrame.maxX <= size.width, "title \(titleFrame) fits the window")
}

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
    page: RivalTitlePage, label: String, content: String
) async throws {
    nativeHostedEnableAccessibility()
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv", visible: leadAndBass)
    defer { storage.removePersistentDomain(forName: suite) }
    let size = CGSize(width: 402, height: 1400)
    let screen: AnyView
    let prefix: String
    switch page {
    case let .detail(rivalId, name, scope):
        screen = AnyView(RivalDetailScreen(session: session, rivalId: rivalId, name: name, scope: scope))
        prefix = "fst.rival-detail"
    case let .rivalry(mode):
        screen = AnyView(RivalryScreen(
            session: session, rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", mode: mode,
            name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"])
        ))
        prefix = "fst.rivalry"
    }
    let host = nativeHostedView(
        NavigationStack { screen }
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: size
    )
    let window = nativeHostedWindow(host, size: size)
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: [content], excluding: ["Loading"])
    let slug = label.lowercased().replacingOccurrences(of: ", ", with: "-").replacingOccurrences(of: " ", with: "-")
    _ = try nativeHostedPNG(image, filename: "rival-title-\(slug).png", environment: "FST_RIVALS_RENDER_OUT")

    let heading = try #require(nativeHostedAccessibilityElement("\(prefix).title", in: host))
    #expect(nativeHostedAccessibilityString(heading, "accessibilityRole") == "AXHeading")
    #expect(nativeHostedAccessibilityString(heading, "accessibilityLabel") == label,
            "title then subtitle, the icon unspoken")
    #expect(!nativeHostedAccessibility(host).identifiers.contains("\(prefix).pinned-title"),
            "no bar copy while the title is in view")
    let headings = rivalsAccessibilityNodes(in: host).filter { $0.role == "AXHeading" }
    #expect(headings.first?.label == label, "the title is the page's first heading: \(headings)")
    #expect(headings.filter { $0.label == label }.count == 1, "the title is read once: \(headings)")
    if case .rivalry = page {
        #expect(headings.map(\.label) == [label], "Rivalry's card repeats no title: \(headings)")
    }

    let titleFrame = try #require(nativeHostedAccessibilityFrame(of: heading, in: host))
    #expect(titleFrame.minX >= 0 && titleFrame.maxX <= size.width, "title \(titleFrame) fits the window")
    let nodes = macAccessibilityTree(host).filter(\.isElement)
    let titleIndex = try #require(nodes.firstIndex { $0.identifier == "\(prefix).title" })
    let contentIndex = try #require(nodes.firstIndex { $0.spokenName.hasPrefix(content) })
    #expect(titleIndex < contentIndex, "the title reads before the page's content")
    #expect(macAccessibilityFindings(nodes) == [], "\(macAccessibilityFindings(nodes))")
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

@MainActor
@Test func allRivalsScreenRendersComboScopeRows() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack {
            AllRivalsScreen(
                session: session,
                scope: .combo(token: "03", instruments: ["Solo_Guitar", "Solo_Bass"])
            )
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 1000)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 1000))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: ["Combo Rivals", "Fixture Rival Golf"])
    _ = try nativeHostedPNG(image, filename: "all-rivals-combo.png", environment: "FST_RIVALS_RENDER_OUT")
    assertRendersContent(host, image: image, containing: ["Combo Rivals", "Fixture Rival Golf"])
}

/// An unresolvable scope (every named instrument raw value is unknown) shows
/// "Unknown Category" rather than an empty or loading board.
@MainActor
@Test func allRivalsScreenRendersUnknownCategoryForUnresolvableScope() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack {
            AllRivalsScreen(session: session, scope: .song(instruments: ["Not_A_Real_Instrument"]))
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 500)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 500))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: ["Unknown Category"])
    _ = try nativeHostedPNG(
        image, filename: "all-rivals-unknown-category.png", environment: "FST_RIVALS_RENDER_OUT"
    )
    assertRendersContent(host, image: image, containing: ["Unknown Category"])
}

@MainActor
@Test func rivalDetailScreenRendersCategorizedSongs() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack {
            RivalDetailScreen(
                session: session, rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", name: "Fixture Rival Golf",
                scope: .song(instruments: ["Solo_Guitar"])
            )
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 1400)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 1400))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(
        host, untilText: ["Closest Battles", "Almost Passed", "Fixture Drift"]
    )
    _ = try nativeHostedPNG(
        image, filename: "rival-detail-categories.png", environment: "FST_RIVALS_RENDER_OUT"
    )
    assertRendersContent(
        host, image: image, containing: ["Closest Battles", "Almost Passed", "Fixture Drift"]
    )
    // #321: each category ends with the shared purple "View All", label first.
    let tree = nativeHostedAccessibility(host)
    #expect(tree.identifiers.contains("fst.rival-detail.category.closest_battles.view-all"))
    #expect(tree.identifiers.contains("fst.rival-detail.category.almost_passed.view-all"))
    #expect(tree.contains("View All, Closest Battles"))
    #expect(!tree.contains("See All"))
}

/// iPhone Duo Rivals pane (#321): the pane header's "View All" link and each category
/// card's purple "View All" keep their own identifiers. The pane and card containers
/// carry identifiers too, so without `.accessibilityElement(children: .contain)` those
/// would shadow every descendant's (see `LeaderboardsJourneyTests`).
@MainActor
@Test func rivalDualDetailPaneExposesViewAllIdentifiers() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let selection = AppRoute.rivalDetail(
        rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", name: "Fixture Rival Golf",
        scope: .song(instruments: ["Solo_Guitar"])
    )
    let size = CGSize(width: 402, height: 700)
    let host = nativeHostedView(
        NavigationStack { RivalDualDetailPane(session: session, selection: selection) }
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: size
    )
    let window = nativeHostedWindow(host, size: size)
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: ["Closest Battles"])
    _ = try nativeHostedPNG(image, filename: "rival-dual-detail-pane.png", environment: "FST_RIVALS_RENDER_OUT")
    assertRendersContent(host, image: image, containing: ["Closest Battles"])
    let tree = nativeHostedAccessibility(host)
    for identifier in [
        "fst.dual.rivals.detail", "fst.dual.rivals.detail.view-all",
        "fst.dual.rivals.category.closest_battles", "fst.dual.rivals.category.closest_battles.view-all",
    ] {
        #expect(tree.identifiers.contains(identifier), "\(identifier) unreachable: \(tree.identifiers)")
    }
    #expect(tree.contains("View All Fixture Rival Golf"))
    #expect(tree.contains("View All, Closest Battles"))
    #expect(!tree.contains("See All"))
}

@MainActor
@Test func rivalDetailScreenRendersNoSharedSongsState() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv-empty")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack {
            RivalDetailScreen(
                session: session, rivalId: routableRivalId, name: "Fixture Player 1",
                scope: .song(instruments: ["Solo_Guitar"])
            )
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 600)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 600))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: ["No Shared Songs"])
    _ = try nativeHostedPNG(
        image, filename: "rival-detail-no-songs.png", environment: "FST_RIVALS_RENDER_OUT"
    )
    // Sparse shared empty state (#377); guards against a transparent capture.
    assertRendersContent(
        host, image: image, minimumNonBackgroundFraction: 0.002, minimumInkFraction: 0.001,
        containing: ["No Shared Songs"]
    )
}

/// A `nil` scope (deep link, cold `DebugLaunchRoute`, or `FindRivalSheet`'s
/// arbitrary search result) reads the web's Settings scopes with
/// `allowLiveFallback=true` (`RivalDetailScopes.settingsScopes`; Lead + Bass → `03`).
@MainActor
@Test func rivalDetailScreenRendersNilScopeFallbackMerge() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(
        accountId: "fixture-riv", visible: leadAndBass
    )
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack {
            RivalDetailScreen(
                session: session, rivalId: routableRivalId, name: "Fixture Player 1",
                scope: nil
            )
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 1400)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 1400))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: ["Closest Battles"], excluding: ["Loading"])
    _ = try nativeHostedPNG(
        image, filename: "rival-detail-fallback-merge.png", environment: "FST_RIVALS_RENDER_OUT"
    )
    assertRendersContent(host, image: image, containing: ["Closest Battles"])
}

/// A `.leaderboard` scope's normal (200) path, complementing the unavailable
/// case below with `leaderboardRivalDetail`'s success branch.
@MainActor
@Test func rivalDetailScreenRendersLeaderboardScopeLoaded() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack {
            RivalDetailScreen(
                session: session, rivalId: "f1c71052e0052ae7143f3b3c750f2f49",
                name: "Fixture Rival Bravo", scope: .leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore)
            )
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 1200)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 1200))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: ["Closest Battles", "Fixture Rival Bravo"])
    _ = try nativeHostedPNG(
        image, filename: "rival-detail-leaderboard-loaded.png", environment: "FST_RIVALS_RENDER_OUT"
    )
    assertRendersContent(host, image: image, containing: ["Closest Battles", "Fixture Rival Bravo"])
}

@MainActor
@Test func rivalDetailScreenRendersUnavailableState() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv-503")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack {
            RivalDetailScreen(
                session: session, rivalId: routableRivalId, name: "Fixture Player 1",
                scope: .leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore)
            )
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 600)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 600))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: ["Scores are updating"], excluding: ["Loading"])
    _ = try nativeHostedPNG(
        image, filename: "rival-detail-unavailable.png", environment: "FST_RIVALS_RENDER_OUT"
    )
    assertRendersContent(host, image: image, containing: ["Scores are updating"])
}

// MARK: - RivalryScreen: full category list, delta-magnitude ordering

/// `closest_battles` sorts by `|rankDelta|` ascending, mirroring
/// `RivalCategorization.categorize` (native `categorizeRivalSongs`); the demo
/// fixture's ties (`rankDelta == 0`) sort first.
@MainActor
@Test func rivalryScreenRendersClosestBattlesInDeltaMagnitudeOrder() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack {
            RivalryScreen(
                session: session, rivalId: "f1c749eb07c32578cfa3e59ec38c03a8",
                mode: "closest_battles", name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"])
            )
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 900)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 900))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(host, untilText: ["Fixture Drift", "Fixture Echo"])
    _ = try nativeHostedPNG(
        image, filename: "rivalry-closest-battles.png", environment: "FST_RIVALS_RENDER_OUT"
    )
    assertRendersContent(host, image: image, containing: ["Fixture Drift", "Fixture Echo"])
    // The demo fixture's rival leads on `fixture-orbit` (delta -20): confirms a
    // rival-leads bucket exists alongside `closest_battles` for the same detail.
    let categories = RivalCategorization.categorize(rivalDetailDemoSongs)
    let closest = try #require(categories.first { $0.key == "closest_battles" })
    let deltas = closest.songs.map { abs($0.rankDelta) }
    #expect(deltas == deltas.sorted())
}

@MainActor
@Test func rivalryScreenRendersEmptyCategoryState() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv-empty")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        NavigationStack {
            RivalryScreen(
                session: session, rivalId: routableRivalId, mode: "closest_battles",
                name: "Fixture Player 1", scope: .song(instruments: ["Solo_Guitar"])
            )
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 500)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 500))
    defer { window.orderOut(nil) }
    let image = try await nativeHostedSettle(
        host, untilText: ["No Songs", "There are no songs in this category."]
    )
    _ = try nativeHostedPNG(
        image, filename: "rivalry-empty-category.png", environment: "FST_RIVALS_RENDER_OUT"
    )
    // Sparse shared empty state (#377); guards against a transparent capture.
    assertRendersContent(
        host, image: image, minimumNonBackgroundFraction: 0.002, minimumInkFraction: 0.001,
        containing: ["No Songs", "There are no songs in this category."]
    )
}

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
@MainActor
private func hostRivalsPageWithTools<Page: View>(
    _ page: Page, registry: PageToolsRegistry, storage: UserDefaults, height: CGFloat
) -> (NSHostingView<NativeHostedRoot<AnyView>>, NSWindow) {
    let size = CGSize(width: 402, height: height)
    let host = nativeHostedView(AnyView(
        NavigationStack { page.pageToolsScope(inSelectedTab: true) }
            .environment(\.pageToolsRegistry, registry)
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark)
    ), size: size)
    return (host, nativeHostedWindow(host, size: size))
}

/// Rivalry is one list of songs, so it offers no Quick Links (owner, #545; pattern
/// `quick-links` R3). VoiceOver reads the songs in drawn order, each named with both
/// ranks, with no "Quick Links" rotor; the iPhone floating page tools read only View Profile
/// (Notifications is in the header's account pill, #632), as a named full 44 pt button (HIG Buttons: "the hit region is at
/// least 44x44 pt"), with no Quick Links entry point.
@MainActor
@Test func rivalryOffersViewProfileButNoQuickLinks() async throws {
    nativeHostedEnableAccessibility()
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let registry = PageToolsRegistry()
    let (host, window) = hostRivalsPageWithTools(
        RivalryScreen(
            session: session, rivalId: routableRivalId, mode: "closest_battles",
            name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"])
        ),
        registry: registry, storage: storage, height: 900
    )
    defer { window.orderOut(nil) }
    let titles = ["Fixture Drift", "Fixture Pulse", "Fixture Orbit", "Fixture Echo"]
    _ = try await nativeHostedSettle(host, untilText: titles)

    let nodes = macAccessibilityTree(host)
    macAccessibilityDump(nodes, name: "rivalry-no-quick-links")
    var rowTitles: [String] = []
    for node in nodes where node.isElement {
        guard let title = titles.first(where: { node.spokenName.hasPrefix("\($0), Lead, you rank") }),
              rowTitles.last != title else { continue }
        rowTitles.append(title)
    }
    #expect(rowTitles == titles, "song rows read in drawn order, named with instrument and both ranks: \(nodes)")
    #expect(hostedRotorEntries(named: "Quick Links", in: host).isEmpty, "no Quick Links rotor")
    #expect(nativeHostedAccessibilityElement("fst.quick-links.open", in: host) == nil)
    #expect(registry.frontItems.map(\.order) == [PageToolOrder.primary], "View Profile is the only page tool")

    let barSize = CGSize(width: 402, height: FloatingPageToolsFit.reservedHeight)
    let bar = nativeHostedView(AnyView(
        FloatingPageToolsBar(registry: registry)
            .environment(\.pageToolsRegistry, registry)
            .environment(\.festivalSession, session)
            .buttonStyle(.borderless)
            .preferredColorScheme(.dark)
    ), size: barSize)
    let barWindow = nativeHostedWindow(bar, size: barSize)
    defer { barWindow.orderOut(nil) }
    let expected = ["fst.rivalry.view-profile"]
    try await nativeHostedSettle(bar, until: {
        expected.allSatisfy { nativeHostedAccessibilityElement($0, in: bar) != nil }
    })
    let barNodes = macAccessibilityTree(bar)
    let controls = barNodes.filter { $0.isElement && $0.role != "AXGroup" }
    #expect(controls.map(\.identifier) == expected, "\(controls)")
    #expect(controls.first?.spokenName == "View Profile")
    #expect(controls.allSatisfy { $0.role == "AXButton" }, "\(controls)")
    #expect(macAccessibilityFindings(barNodes).isEmpty, "\(macAccessibilityFindings(barNodes))")
    let profile = try #require(nativeHostedAccessibilityFrame("fst.rivalry.view-profile", in: bar))
    #expect(profile.width >= FloatingPageToolsFit.slot - 0.5 && profile.height >= FloatingPageToolsFit.slot - 0.5,
            "\(profile)")
}

/// Rival Detail keeps Quick Links: its entries are the category cards, not songs
/// (#545 leaves sectioned Rivals pages alone). View Profile comes first, Quick Links
/// last, and the rotor reads the categories in page order.
@MainActor
@Test func rivalDetailKeepsCategoryQuickLinks() async throws {
    nativeHostedEnableAccessibility()
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let registry = PageToolsRegistry()
    let (host, window) = hostRivalsPageWithTools(
        RivalDetailScreen(
            session: session, rivalId: routableRivalId, name: "Fixture Rival Golf",
            scope: .song(instruments: ["Solo_Guitar"])
        ),
        registry: registry, storage: storage, height: 1800
    )
    defer { window.orderOut(nil) }
    let categories = ["Closest Battles", "Almost Passed", "Barely Winning", "Pulling Forward"]
    var rotor: [String] = []
    try await nativeHostedSettle(host, timeout: .seconds(60)) {
        rotor = hostedRotorEntries(named: "Quick Links", in: host)
        return rotor == categories && registry.frontItems.count == 2
    }
    #expect(rotor == categories)
    #expect(registry.frontItems.map(\.order) == [PageToolOrder.primary, PageToolOrder.quickLinks])
}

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

@MainActor
@Test func findRivalSheetRendersEnterQueryState() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        FindRivalSheet(session: session)
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: CGSize(width: 390, height: 700)
    )
    let image = try await nativeHostedSettle(
        host, untilText: ["Enter at least two characters to search for a rival."]
    )
    _ = try nativeHostedPNG(image, filename: "find-rival-enter-query.png", environment: "FST_RIVALS_RENDER_OUT")
    assertRendersContent(
        host, image: image, containing: ["Enter at least two characters to search for a rival."]
    )
}

@MainActor
@Test func findRivalSheetRendersLoadingThenResults() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        FindRivalSheet(session: session)
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: CGSize(width: 390, height: 700)
    )
    try typeIntoFindRival("Fixture", host: host)
    // Under the 250ms debounce: still `.loading`. Only the painted sheet and query
    // are asserted here — a busy parallel run can outlast the debounce window.
    try await Task.sleep(for: .milliseconds(60))
    host.layoutSubtreeIfNeeded()
    let loading = try nativeHostedImage(host)
    _ = try nativeHostedPNG(loading, filename: "find-rival-loading.png", environment: "FST_RIVALS_RENDER_OUT")
    assertRendersContent(host, image: loading, containing: ["Find a Rival", "Fixture"])
    // Past the debounce plus the real network round trip: `.results`.
    let results = try await nativeHostedSettle(
        host, untilText: ["View rivalry with Fixture Player 1"]
    )
    _ = try nativeHostedPNG(results, filename: "find-rival-results.png", environment: "FST_RIVALS_RENDER_OUT")
    assertRendersContent(
        host, image: results,
        containing: ["View rivalry with Fixture Player 1", "View rivalry with Fixture Player 2"],
        notContaining: ["Searching Players"]
    )
}

@MainActor
@Test func findRivalSheetRendersEmptyResultsState() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        FindRivalSheet(session: session)
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: CGSize(width: 390, height: 700)
    )
    try typeIntoFindRival("zzz-nobody", host: host)
    let image = try await nativeHostedSettle(host, untilText: ["No player results were returned."])
    _ = try nativeHostedPNG(image, filename: "find-rival-empty.png", environment: "FST_RIVALS_RENDER_OUT")
    assertRendersContent(
        host, image: image, containing: ["No player results were returned.", "Retry Search"],
        notContaining: ["Searching Players"]
    )
}

/// Clearing back to an empty query resets to `.enterQuery` without a stale
/// results list lingering (`.onChange(of: query)`).
@MainActor
@Test func findRivalSheetResetsToEnterQueryAfterClearing() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        FindRivalSheet(session: session)
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: CGSize(width: 390, height: 700)
    )
    try typeIntoFindRival("Fixture", host: host)
    let withResults = try await nativeHostedSettle(
        host, untilText: ["View rivalry with Fixture Player 1"]
    )
    try typeIntoFindRival("", host: host)
    let cleared = try await nativeHostedSettle(
        host, untilText: ["Enter at least two characters to search for a rival."]
    )
    assertRendersContent(
        host, image: cleared,
        containing: ["Enter at least two characters to search for a rival."],
        notContaining: ["View rivalry with"]
    )
    _ = try nativeHostedPNG(
        withResults, filename: "find-rival-before-clear.png", environment: "FST_RIVALS_RENDER_OUT"
    )
    let clearedPNG = try nativeHostedPNG(
        cleared, filename: "find-rival-after-clear.png", environment: "FST_RIVALS_RENDER_OUT"
    )
    #expect(!clearedPNG.isEmpty)
}

@MainActor
@Test func findRivalSheetRendersFailedSearchState() async throws {
    let (session, storage, suite) = try await rivalsFixtureSession(accountId: "fixture-riv")
    defer { storage.removePersistentDomain(forName: suite) }
    let host = nativeHostedView(
        FindRivalSheet(session: session)
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: CGSize(width: 390, height: 700)
    )
    // The shared fixture's `/api/account/search` returns HTTP 503 for "busy".
    try typeIntoFindRival("busy", host: host)
    let image = try await nativeHostedSettle(host, untilText: ["Player search unavailable"])
    _ = try nativeHostedPNG(image, filename: "find-rival-failed.png", environment: "FST_RIVALS_RENDER_OUT")
    assertRendersContent(
        host, image: image, containing: ["Player search unavailable", "Retry Search"],
        notContaining: ["Searching Players"]
    )
}
#endif
