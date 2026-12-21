#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

@Suite(.serialized) @MainActor
struct AKSuggestionsPreferencesTests {
    private func suite() throws -> (String, UserDefaults) {
        let name = "fst.tests.ak-suggestions-prefs.\(UUID().uuidString)"
        return (name, try #require(UserDefaults(suiteName: name)))
    }

    private func page(_ defaults: UserDefaults, root: Bool = false) throws -> AKSuggestionsController {
        let session = FestivalSession(
            factory: { Issue.record("service factory reached"); throw FestivalAPIError.invalidResource },
            artwork: ArtworkCache(networkGate: .open(preferences: defaults, notificationCenter: NotificationCenter())),
            artworkSettingsStorage: defaults
        )
        let model = MacAppModel(session: session, storage: nil, preferences: defaults)
        let context = AKContext(model: model, navigator: nil, section: .suggestions)
        if root {
            return try #require(AKRouteDestination.root(for: .suggestions, context: context) as? AKSuggestionsController)
        }
        return AKSuggestionsController(context: context)
    }

    private func read(_ defaults: UserDefaults) -> SuggestionFilterSettings {
        PagePreferenceStore(defaults: defaults).value(PagePreferences.suggestionsFilter)
    }

    @Test func filterReadsEachPageOwnStoreAtFirstAccess() throws {
        let (mName, m) = try suite()
        defer { m.removePersistentDomain(forName: mName) }
        let (nName, n) = try suite()
        defer { n.removePersistentDomain(forName: nName) }
        var seedM = SuggestionFilterSettings.defaults()
        seedM.setInstrumentEnabled(.bass, enabled: false)
        var seedN = SuggestionFilterSettings.defaults()
        seedN.setInstrumentEnabled(.drums, enabled: false)
        try #require(seedM != seedN && seedM != .defaults() && seedN != .defaults())
        PagePreferenceStore(defaults: m).set(PagePreferences.suggestionsFilter, seedM)
        PagePreferenceStore(defaults: n).set(PagePreferences.suggestionsFilter, seedN)
        let pageM = try page(m, root: true)
        let pageN = try page(n)
        var lateM = seedM
        lateM.setInstrumentEnabled(.lead, enabled: false)
        try #require(lateM != seedM && lateM != seedN && lateM != .defaults())
        PagePreferenceStore(defaults: m).set(PagePreferences.suggestionsFilter, lateM)

        #expect(pageM.model.filter == read(m))
        #expect(read(m) == lateM)
        #expect(pageN.model.filter == read(n))
        #expect(read(n) == seedN)
        #expect(!pageM.isViewLoaded && !pageN.isViewLoaded)

        m.removePersistentDomain(forName: mName)
        #expect(m.persistentDomain(forName: mName)?.isEmpty != false)
        n.removePersistentDomain(forName: nName)
        #expect(n.persistentDomain(forName: nName)?.isEmpty != false)
    }

    @Test func filterApplyPersistsOnlyToOwnStore() throws {
        let (mName, m) = try suite()
        defer { m.removePersistentDomain(forName: mName) }
        let (nName, n) = try suite()
        defer { n.removePersistentDomain(forName: nName) }
        var seedM = SuggestionFilterSettings.defaults()
        seedM.setInstrumentEnabled(.bass, enabled: false)
        var seedN = SuggestionFilterSettings.defaults()
        seedN.setInstrumentEnabled(.drums, enabled: false)
        try #require(seedM != seedN && seedM != .defaults() && seedN != .defaults())
        PagePreferenceStore(defaults: m).set(PagePreferences.suggestionsFilter, seedM)
        PagePreferenceStore(defaults: n).set(PagePreferences.suggestionsFilter, seedN)
        let pageM = try page(m, root: true)
        #expect(pageM.model.filter == read(m))
        var next = seedM
        next.setInstrumentEnabled(.lead, enabled: false)
        try #require(next != seedM)
        pageM.applyFilter(next)

        #expect(read(m) == next.sanitized())
        #expect(pageM.model.filter == next)
        #expect(read(n) == seedN)
        let fresh = try page(m)
        #expect(fresh.model.filter == next.sanitized())
        #expect(!pageM.isViewLoaded && !fresh.isViewLoaded)

        m.removePersistentDomain(forName: mName)
        #expect(m.persistentDomain(forName: mName)?.isEmpty != false)
        n.removePersistentDomain(forName: nName)
        #expect(n.persistentDomain(forName: nName)?.isEmpty != false)
    }
}
#endif
