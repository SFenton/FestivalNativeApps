import Foundation
import Testing
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

private struct PublicationFixture: HTTPTransport {
    let ready: Bool
    let status: Int

    /// Return a fixture publication without contacting any live service.
    ///
    /// - Parameter request: Local API request sent by the view.
    /// - Returns: A synthetic publication, or the requested error status.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard request.url?.path == "/api/publication" else {
            return HTTPResult(status: 404, data: Data())
        }
        let bytes = Data("""
        {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
        "readyForPinning":\(ready),"pinningEnabled":\(ready),"unreadySurfaces":[]}
        """.utf8)
        return HTTPResult(status: status, data: bytes)
    }
}

#if DEBUG
/// A focused fixture reset must not discard the user's other choices or selection.
@Test func nativeFixtureResetsOnlyTheRequestedDomains() throws {
    let suite = "fst.tests.launch-resets.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let pages = PagePreferenceStore(defaults: defaults)
    pages.set(PagePreferences.songsInstrument, .lead)
    let profile = Data("fixture".utf8)
    defaults.set(profile, forKey: SelectedPlayerIdentity.storageKey)
    defaults.set(false, forKey: ArtworkSettingsKey.syncEnabled.rawValue)
    defaults.set(Data("{}".utf8), forKey: FirstRunSeenStore.storageKey)
    defaults.set(true, forKey: "fst.accessibility.reduceMotion")
    defaults.set(true, forKey: "fst.settings.pathUnavailableWarningDismissed")
    defaults.set(false, forKey: "fst.settings.showLead")
    FestivalLaunchResets.applyIfRequested(environment: [
        "FST_UI_TEST_RESET_SONG_CARDS": "1", "FST_UI_TEST_RESET_VISUALS": "1",
    ], defaults: defaults)
    #expect(defaults.object(forKey: "fst.accessibility.reduceMotion") == nil)
    #expect(defaults.object(forKey: "fst.settings.showLead") == nil)
    #expect(defaults.bool(forKey: "fst.settings.pathUnavailableWarningDismissed"))
    #expect(defaults.data(forKey: FirstRunSeenStore.storageKey) != nil)
    #expect(pages.value(PagePreferences.songsInstrument) == .lead)
    FestivalLaunchResets.applyIfRequested(environment: [
        "FST_UI_TEST_RESET_PATH_WARNING": "1", "FST_UI_TEST_RESET_FIRST_RUN": "1",
        "FST_UI_TEST_RESET_PAGE_PREFERENCES": "1",
    ], defaults: defaults)
    #expect(defaults.object(forKey: "fst.settings.pathUnavailableWarningDismissed") == nil)
    #expect(defaults.data(forKey: FirstRunSeenStore.storageKey) == nil)
    #expect(pages.value(PagePreferences.songsInstrument) == nil)
    #expect(defaults.data(forKey: SelectedPlayerIdentity.storageKey) == profile)
    #expect(defaults.object(forKey: ArtworkSettingsKey.syncEnabled.rawValue) as? Bool == false)
}
#endif

/// The last chart cannot disappear, while a hidden chart may always return.
@Test func settingsInstrumentMinimum() {
    #expect(!SettingsScreen.canToggleInstrument(activeCount: 1, currentlyShown: true))
    #expect(SettingsScreen.canToggleInstrument(activeCount: 2, currentlyShown: true))
    #expect(SettingsScreen.canToggleInstrument(activeCount: 0, currentlyShown: false))
}

/// Reset only native app preferences, leaving profile and tab state intact.
@MainActor
@Test func settingsResetDoesNotEraseProfileOrTabHistory() throws {
    let suite = "fst.tests.settings-reset.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(false, forKey: "fst.settings.showLead")
    defaults.set(true, forKey: "fst.settings.hideShop")
    defaults.set(true, forKey: "fst.accessibility.reduceMotion")
    defaults.set("kept-profile", forKey: "fst:selectedProfile")
    defaults.set("kept-tabs", forKey: "fst:tabRoutes")

    SettingsRegistry.resetAll(in: defaults)

    #expect(defaults.bool(forKey: "fst.settings.showLead"))
    #expect(!defaults.bool(forKey: "fst.settings.hideShop"))
    #expect(!defaults.bool(forKey: "fst.accessibility.reduceMotion"))
    #expect(defaults.string(forKey: "fst:selectedProfile") == "kept-profile")
    #expect(defaults.string(forKey: "fst:tabRoutes") == "kept-tabs")
}
#if DEBUG
/// Debug fixtures can only use loopback; invalid or production scenarios fail loudly.
@Test func launchConfigurationRejectsInvalidFixtureOrigins() throws {
    _ = try FestivalClientFactory.makeClient(environment: [
        "FST_API_BASE_URL": "http://127.0.0.1:8765",
        "FST_FIXTURE_SCENARIO": "empty",
    ])
    #expect(throws: FestivalAPIError.invalidResource) {
        try FestivalClientFactory.makeClient(environment: [
            "FST_FIXTURE_SCENARIO": "unknown",
        ])
    }
    #expect(throws: FestivalAPIError.invalidResource) {
        try FestivalClientFactory.makeClient(environment: [
            "FST_API_BASE_URL": "https://festivalscoretracker.com",
            "FST_FIXTURE_SCENARIO": "error",
        ])
    }
}
#endif

/// Ordinary launches read public service data, while tests opt into local fixtures.
@Test func launchDefaultsToPublicServiceWithoutAKey() async throws {
    let live = try FestivalClientFactory.makeClient(environment: [:])
    let liveOrigin = await live.baseURL.absoluteString
    #expect(liveOrigin == "https://festivalscoretracker.com")
    #if DEBUG
    let fixture = try FestivalClientFactory.makeClient(environment: [
        "FST_API_BASE_URL": "http://127.0.0.1:8765",
    ])
    let fixtureHost = await fixture.baseURL.host
    #expect(fixtureHost == "127.0.0.1")
    #endif
}
