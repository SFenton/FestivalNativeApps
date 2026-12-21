#if os(macOS)
import AppKit
import Foundation
import Testing
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Fixture session
//
// `SettingsScreen`'s only reads (Service Info, Service Version) fail instantly on this
// throwing session, so every state here is driven purely by the
// `@AppStorage` values seeded into a private `UserDefaults` suite passed as
// `.defaultAppStorage`, matching `SettingsPersistenceTests.swift`'s own
// direct-`UserDefaults` approach for the same registry.

@MainActor
private func settingsSession(selected: Bool) -> FestivalSession {
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    guard selected else { return session }
    let suite = "fst.tests.settings-session.\(UUID().uuidString)"
    let storage = UserDefaults(suiteName: suite)!
    let identity: [String: String] = ["accountId": "fixture-player-1", "displayName": "Fixture Player 1"]
    storage.set(try! JSONSerialization.data(withJSONObject: identity), forKey: SelectedPlayerIdentity.storageKey)
    return FestivalSession(factory: { throw FestivalAPIError.invalidResource }, selectionStorage: storage)
}


@MainActor
private func freshSuite() -> UserDefaults {
    let name = "fst.tests.settings.\(UUID().uuidString)"
    return UserDefaults(suiteName: name)!
}

// MARK: - Default states



// MARK: - Expanded App Settings (leeway slider, visual order summary)


// MARK: - Item Shop hidden disables highlight toggle


// MARK: - Single visible instrument disables its own toggle


// MARK: - Accessibility overrides


// MARK: - Inline reorder lists (operator batch 6, item 6.11)


/// Settings hides the Third-Party Licenses row when a build has no third-party software
/// (the current Apple build) and shows it automatically when a build lists dependencies.

/// In the list/detail Settings, turning Independent Visual Order off while Song Row
/// Visual Order is open on the right closes it to the placeholder (`split-panes` R6,
/// issue #372); the chevron row leaves the list.


// MARK: - SettingsServiceSummary (pure logic, exercised via the Service section's message builder)

@MainActor
@Test func settingsServiceSummaryDescribesEveryPublicationOutcome() {
    func payload(publicationId: Int?, isStale: Bool) -> CatalogPayload {
        CatalogPayload(
            catalog: SongsResponse(count: 0, currentSeason: nil, songs: []),
            publicationId: publicationId, observedPublicationId: 7, isStale: isStale
        )
    }
    #expect(SettingsServiceSummary.message(for: payload(publicationId: 7, isStale: false)) == "Publication 7")
    #expect(
        SettingsServiceSummary.message(for: payload(publicationId: nil, isStale: false))
            == "Publication 7; songs live (publication unverified)"
    )
    #expect(
        SettingsServiceSummary.message(for: payload(publicationId: 7, isStale: true))
            == "Publication 7; songs offline - showing verified cached data"
    )
    #expect(
        SettingsServiceSummary.message(for: payload(publicationId: nil, isStale: true))
            == "Publication 7; songs offline - last seen (publication unverified)"
    )
}
// MARK: - Fixture-only publication check and What's New pull-down (batch 6)

@Test func fixtureToolsOnlyRenderForLoopbackOriginsInDebug() {
    #expect(SettingsFixtureTools.isEnabled(environment: ["FST_API_BASE_URL": "http://127.0.0.1:8765"]))
    #expect(SettingsFixtureTools.isEnabled(environment: ["FST_API_BASE_URL": "http://localhost:8765"]))
    #expect(!SettingsFixtureTools.isEnabled(environment: [:]))
    #expect(!SettingsFixtureTools.isEnabled(
        environment: ["FST_API_BASE_URL": "https://festivalscoretracker.com"]
    ))
}

@Test func whatsNewPullDownDismissesOnlyPastThreshold() {
    #expect(!PullDownToDismiss.shouldDismiss(pull: 0))
    #expect(!PullDownToDismiss.shouldDismiss(pull: PullDownToDismiss.threshold - 1))
    #expect(PullDownToDismiss.shouldDismiss(pull: PullDownToDismiss.threshold))
}

#endif
