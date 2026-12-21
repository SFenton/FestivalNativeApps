#if os(macOS)
import AppKit
import Foundation
import FestivalAppSupport
import FestivalCore
import Testing
@testable import FestivalUI

// MARK: - Rivals preferences

@Suite(.serialized)
@MainActor
struct AKRivalsPreferencesTests {
    /// - Parameter d: The suite owned by the page model.
    /// - Returns: A context with isolated artwork and no selected player.
    private func make(_ d: UserDefaults) -> AKContext {
        let session = FestivalSession(
            factory: { Issue.record("service factory reached"); throw FestivalAPIError.invalidResource },
            artwork: ArtworkCache(networkGate: .open(preferences: d, notificationCenter: NotificationCenter())),
            artworkSettingsStorage: d
        )
        return AKContext(model: MacAppModel(session: session, storage: nil, preferences: d), navigator: nil, section: .rivals)
    }

    /// Verifies root dispatch and the internal handoff use their own suites on first identity access.
    @Test func hubFirstIdentityReadsEachOwnersSuite() throws {
        let nA = "fst.tests.ak-rivals-prefs.\(UUID().uuidString)"
        let a = try #require(UserDefaults(suiteName: nA))
        defer { a.removePersistentDomain(forName: nA) }
        let nB = "fst.tests.ak-rivals-prefs.\(UUID().uuidString)"
        let b = try #require(UserDefaults(suiteName: nB))
        defer { b.removePersistentDomain(forName: nB) }

        let owned = try #require(AKRouteDestination.root(for: .rivals, context: make(a)) as? AKRivalsController)
        let handed = AKRivalsController(context: make(a))
        handed.settings = b

        for d in [a, b] { d.set(true, forKey: ExperimentalRanks.storageKey) }
        PagePreferenceStore(defaults: a).set(PagePreferences.rivalsRankBy, .fcrate)
        PagePreferenceStore(defaults: b).set(PagePreferences.rivalsRankBy, .adjusted)

        #expect(owned.pageIdentity.hasSuffix("|true|fcrate|0"))
        #expect(handed.pageIdentity.hasSuffix("|true|adjusted|0"))
        #expect(!owned.isViewLoaded && !handed.isViewLoaded)
        #expect(PagePreferenceStore(defaults: a).value(PagePreferences.rivalsRankBy) == .fcrate)
        #expect(PagePreferenceStore(defaults: b).value(PagePreferences.rivalsRankBy) == .adjusted)

        a.removePersistentDomain(forName: nA)
        b.removePersistentDomain(forName: nB)
        #expect(a.persistentDomain(forName: nA)?.isEmpty != false)
        #expect(b.persistentDomain(forName: nB)?.isEmpty != false)
    }
}

#endif
