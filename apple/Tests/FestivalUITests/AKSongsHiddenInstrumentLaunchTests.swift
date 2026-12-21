#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Hidden saved instrument at Songs launch

@MainActor
private func hiddenInstrumentRows(_ page: AKSongsViewController) -> [String] {
    page.view.layoutSubtreeIfNeeded()
    return akJourneyAX(page.view)
        .filter { $0.role == "AXButton" && $0.id.hasPrefix("fst.songs.row.") }
        .map(\.id)
}

@MainActor
private func hiddenInstrumentPage(
    defaults: UserDefaults, session: FestivalSession
) throws -> AKSongsViewController {
    let model = MacAppModel(session: session, storage: nil, preferences: defaults, initial: .songs)
    let context = AKContext(model: model, navigator: nil)
    return try #require(AKSongsRoutes.root(for: .songs, context: context) as? AKSongsViewController)
}

@MainActor
@Test func akSongsHiddenInstrumentLaunchProjection() async throws {
    let defaults = try #require(AKHostedPreferences(id: UUID()))
    let preferences = PagePreferenceStore(defaults: defaults)
    defaults.set(false, forKey: "fst.settings.showBass")
    preferences.set(PagePreferences.songsInstrument, .bass)
    preferences.set(PagePreferences.songsSort, SongsSortPreference(mode: .intensity, ascending: true))
    let visible = FestivalLaunchResets.visibleInstruments(in: defaults)
    #expect(!visible.contains(.bass))

    // This is the same priming operation as MacAppModel's production launch, using private defaults.
    preferences.primeAtLaunch(visibleInstruments: visible)
    #expect(preferences.value(PagePreferences.songsInstrument) == .bass)
    #expect(preferences.value(PagePreferences.songsSort).mode == .intensity)
    let session = try await akJourneySession()
    let page = try hiddenInstrumentPage(defaults: defaults, session: session)
    let window = akJourneyWindow(page)
    defer { window.close() }
    try await akJourneyAwait { hiddenInstrumentRows(page).count == 2 }
    #expect(hiddenInstrumentRows(page) == ["fst.songs.row.fixture-orbit", "fst.songs.row.fixture-pulse"])
    #expect(akJourneyAX(page.view).contains { $0.name.localizedCaseInsensitiveContains("sort paused") })
}

@MainActor
@Test func akSongsHiddenInstrumentPageProjectionWithoutPriming() async throws {
    let defaults = try #require(AKHostedPreferences(id: UUID()))
    let preferences = PagePreferenceStore(defaults: defaults)
    defaults.set(false, forKey: "fst.settings.showBass")
    preferences.set(PagePreferences.songsInstrument, .bass)
    let session = try await akJourneySession()
    let page = try hiddenInstrumentPage(defaults: defaults, session: session)
    let window = akJourneyWindow(page)
    defer { window.close() }
    try await akJourneyAwait { !hiddenInstrumentRows(page).isEmpty }
    #expect(preferences.value(PagePreferences.songsInstrument) == .bass)
    #expect(hiddenInstrumentRows(page) == ["fst.songs.row.fixture-orbit", "fst.songs.row.fixture-pulse"])
}

@MainActor
@Test func akSongsHiddenInstrumentSortProjectionWithoutPriming() async throws {
    let defaults = try #require(AKHostedPreferences(id: UUID()))
    let preferences = PagePreferenceStore(defaults: defaults)
    defaults.set(false, forKey: "fst.settings.showLead")
    preferences.set(PagePreferences.songsInstrument, .lead)
    preferences.set(PagePreferences.songsSort, SongsSortPreference(mode: .intensity, ascending: true))
    let session = try await akJourneySession()
    let page = try hiddenInstrumentPage(defaults: defaults, session: session)
    let window = akJourneyWindow(page)
    defer { window.close() }
    try await akJourneyAwait { hiddenInstrumentRows(page).count == 2 }
    #expect(hiddenInstrumentRows(page) == ["fst.songs.row.fixture-orbit", "fst.songs.row.fixture-pulse"])
    #expect(akJourneyAX(page.view).contains { $0.name.localizedCaseInsensitiveContains("sort paused") })
}

@MainActor
@Test func akSongsVisibleInstrumentLaunchControl() async throws {
    let defaults = try #require(AKHostedPreferences(id: UUID()))
    let preferences = PagePreferenceStore(defaults: defaults)
    preferences.set(PagePreferences.songsInstrument, .lead)
    preferences.set(PagePreferences.songsSort, SongsSortPreference(mode: .intensity, ascending: true))
    preferences.primeAtLaunch(visibleInstruments: FestivalLaunchResets.visibleInstruments(in: defaults))
    #expect(preferences.value(PagePreferences.songsInstrument) == .lead)
    #expect(preferences.value(PagePreferences.songsSort).mode == .intensity)
    let session = try await akJourneySession()
    let page = try hiddenInstrumentPage(defaults: defaults, session: session)
    let window = akJourneyWindow(page)
    defer { window.close() }
    try await akJourneyAwait { hiddenInstrumentRows(page).count == 2 }
    #expect(hiddenInstrumentRows(page) == ["fst.songs.row.fixture-pulse", "fst.songs.row.fixture-orbit"])
}
#endif
