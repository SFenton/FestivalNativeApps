import Foundation
import Testing
import FestivalCore
@testable import FestivalUI
#if os(iOS)
import UIKit
#endif

@MainActor
@Suite("First Run center store install", .serialized)
struct FirstRunCenterStoreInstallTests {
    private struct Fixture {
        let selection: UserDefaults
        let selectionName: String
        let seen: UserDefaults
        let seenName: String
        let session: FestivalSession

        func remove() {
            selection.removePersistentDomain(forName: selectionName)
            seen.removePersistentDomain(forName: seenName)
            #expect(selection.persistentDomain(forName: selectionName)?.isEmpty != false)
            #expect(seen.persistentDomain(forName: seenName)?.isEmpty != false)
        }
    }

    private func fixture() throws -> Fixture {
        let selectionName = "fst.tests.st.\(UUID().uuidString)"
        let seenName = "fst.tests.st.\(UUID().uuidString)"
        let selection = try #require(UserDefaults(suiteName: selectionName))
        let seen = try #require(UserDefaults(suiteName: seenName))
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource },
                                      selectionStorage: selection, artworkSettingsStorage: selection)
        return Fixture(selection: selection, selectionName: selectionName, seen: seen, seenName: seenName, session: session)
    }

    @Test func stInstallFirstRunCenterKeepsFirstInstalledIdentity() throws {
        let f = try fixture()
        defer { f.remove() }
        let center = FirstRunCenter(store: FirstRunSeenStore(defaults: f.seen), debugMode: .normal)
        let replacement = FirstRunCenter(store: FirstRunSeenStore(defaults: f.seen), debugMode: .normal)
        #expect(f.session.installFirstRunCenter(center))
        #expect(f.session.firstRunCenter === center)
        #expect(!f.session.installFirstRunCenter(replacement))
        #expect(f.session.firstRunCenter === center)

        let g = try fixture()
        defer { g.remove() }
        let existing = g.session.firstRunCenter
        let candidate = FirstRunCenter(store: FirstRunSeenStore(defaults: g.seen), debugMode: .normal)
        #expect(!g.session.installFirstRunCenter(candidate))
        #expect(g.session.firstRunCenter === existing)
    }

    @Test func stInstalledFirstRunCentersAreIndependentPerSession() throws {
        let a = try fixture()
        defer { a.remove() }
        let b = try fixture()
        defer { b.remove() }
        let first = FirstRunCenter(store: FirstRunSeenStore(defaults: a.seen), debugMode: .normal)
        let second = FirstRunCenter(store: FirstRunSeenStore(defaults: b.seen), debugMode: .normal)
        #expect(a.session.installFirstRunCenter(first))
        #expect(b.session.installFirstRunCenter(second))
        #expect(a.session.firstRunCenter === first)
        #expect(b.session.firstRunCenter === second)
        #expect(first !== second)
    }

    @Test func stInstalledFirstRunCenterPersistsSeenOnlyInItsSuite() throws {
        let f = try fixture()
        defer { f.remove() }
        let center = FirstRunCenter(store: FirstRunSeenStore(defaults: f.seen), debugMode: .normal)
        try #require(f.session.installFirstRunCenter(center))
        let slides = FirstRunCatalog.slides(for: .songs)
        try #require(!slides.isEmpty)
        center.close(page: .songs, offered: slides, viewed: slides)
        let readback = try #require(UserDefaults(suiteName: f.seenName))
        let seen = FirstRunSeenStore(defaults: readback).load()
        #expect(Set(slides.map(\.id)).isSubset(of: Set(seen.keys)))
    }

    @Test func stNeverInstalledFirstRunSuiteStaysEmpty() throws {
        let f = try fixture()
        defer { f.remove() }
        let otherName = "fst.tests.st.\(UUID().uuidString)"
        let other = try #require(UserDefaults(suiteName: otherName))
        defer {
            other.removePersistentDomain(forName: otherName)
            #expect(other.persistentDomain(forName: otherName)?.isEmpty != false)
        }
        let center = FirstRunCenter(store: FirstRunSeenStore(defaults: f.seen), debugMode: .normal)
        let candidate = FirstRunCenter(store: FirstRunSeenStore(defaults: other), debugMode: .normal)
        try #require(f.session.installFirstRunCenter(center))
        #expect(f.session.firstRunCenter !== candidate)
        #expect(FirstRunSeenStore(defaults: other).load().isEmpty)
        #expect(other.persistentDomain(forName: otherName)?.isEmpty != false)
    }
}

@MainActor
@Suite("First Run center session state", .serialized)
struct FirstRunCenterSessionTests {
    private func store() throws -> (String, FirstRunSeenStore) {
        let suite = "fst.tests.first-run.center.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (suite, FirstRunSeenStore(defaults: defaults))
    }

    private func anonymousSongsContext(shopHighlightEnabled: Bool = false) -> FirstRunGateContext {
        FirstRunPresentationPolicy.gateContext(
            for: .songs,
            hasPlayer: false,
            hideShop: !shopHighlightEnabled,
            disableShopHighlighting: false,
            experimentalRanks: false,
            alwaysShow: false
        )
    }

    @Test func closeSuppressesAllOfferedSlidesButPersistsOnlyViewedSlides() throws {
        let (suite, store) = try store()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let center = FirstRunCenter(store: store, debugMode: .normal)
        let context = anonymousSongsContext()
        let offered = center.pendingSlides(for: .songs, context: context)
        #expect(offered.map(\.id) == [
            "songs-song-list", "songs-sort", "songs-navigation",
        ])
        #expect(center.claim(FirstRunPageKey.songs.rawValue))

        center.close(page: .songs, offered: offered, viewed: [offered[0]])

        #expect(center.closedThisSession == Set(offered.map(\.id)))
        #expect(Set(store.load().keys) == [offered[0].id])
        #expect(center.pendingSlides(for: .songs, context: context).isEmpty)

        let relaunched = FirstRunCenter(store: store, debugMode: .normal)
        #expect(relaunched.pendingSlides(for: .songs, context: context).map(\.id) == [
            "songs-sort", "songs-navigation",
        ])
    }

    @Test func newlyGatePassingSongsSlidesAppearWithoutReofferingClosedSlides() throws {
        let (suite, store) = try store()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let center = FirstRunCenter(store: store, debugMode: .normal)
        let anonymous = anonymousSongsContext(shopHighlightEnabled: true)
        let offered = center.pendingSlides(for: .songs, context: anonymous)
        #expect(center.claim(FirstRunPageKey.songs.rawValue))

        center.close(page: .songs, offered: offered, viewed: [offered[0]])

        #expect(center.pendingSlides(for: .songs, context: anonymous).isEmpty)
        let selected = FirstRunPresentationPolicy.gateContext(
            for: .songs,
            hasPlayer: true,
            hideShop: false,
            disableShopHighlighting: false,
            experimentalRanks: false,
            alwaysShow: false
        )
        #expect(center.pendingSlides(for: .songs, context: selected).map(\.id) == [
            "songs-filter", "songs-icons", "songs-metadata",
        ])
    }

    @Test func forceBypassesSessionSuppressionAndOffNeverOffersSlides() throws {
        let (suite, store) = try store()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let context = FirstRunPresentationPolicy.gateContext(
            for: .songs,
            hasPlayer: false,
            hideShop: true,
            disableShopHighlighting: false,
            experimentalRanks: false,
            alwaysShow: true
        )
        let forced = FirstRunCenter(store: store, debugMode: .force)
        let offered = forced.pendingSlides(for: .songs, context: context)
        #expect(!offered.isEmpty)
        #expect(forced.claim(FirstRunPageKey.songs.rawValue))
        forced.close(page: .songs, offered: offered, viewed: [offered[0]])
        #expect(forced.pendingSlides(for: .songs, context: context).map(\.id) == offered.map(\.id))

        let off = FirstRunCenter(store: store, debugMode: .off)
        #expect(off.pendingSlides(for: .songs, context: context).isEmpty)
    }

    @Test func earlyClosedReplayPreservesEarlierSeenState() throws {
        let (suite, store) = try store()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let catalog = FirstRunCatalog.slides(for: .songs)
        store.markSeen(catalog, at: Date(timeIntervalSince1970: 1_000))
        let originalKeys = Set(store.load().keys)
        let center = FirstRunCenter(store: store, debugMode: .normal)
        let replay = try #require(center.beginReplay(.songs))
        #expect(replay.map(\.id) == catalog.map(\.id))

        center.close(page: .songs, offered: replay, viewed: [replay[0]])

        #expect(Set(store.load().keys) == originalKeys)
        #expect(center.activeKey == nil)
        let context = FirstRunPresentationPolicy.gateContext(
            for: .songs, hasPlayer: true, hideShop: false, disableShopHighlighting: false,
            experimentalRanks: true, alwaysShow: false
        )
        #expect(center.pendingSlides(for: .songs, context: context).isEmpty)
        #expect(
            FirstRunCenter(store: store, debugMode: .normal)
                .pendingSlides(for: .songs, context: context)
                .isEmpty
        )
    }

    @Test func replayCannotClaimAnOccupiedSlot() throws {
        let (suite, store) = try store()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let center = FirstRunCenter(store: store, debugMode: .normal)

        #expect(center.claim(FirstRunPageKey.shop.rawValue))
        #expect(center.beginReplay(.songs) == nil)
        #expect(center.activeKey == FirstRunPageKey.shop.rawValue)
        center.release(FirstRunPageKey.shop.rawValue)

        #expect(center.claim(WhatsNewGate.slotKey))
        #expect(center.beginReplay(.songs) == nil)
        #expect(center.activeKey == WhatsNewGate.slotKey)
    }

    #if os(iOS)
    @Test func watcherDisappearanceKeepsAnActivePresentationSlot() throws {
        let (suite, store) = try store()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let center = FirstRunCenter(store: store, debugMode: .normal)
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let watcher = UKFirstRunPageWatcher(
            page: .songs, session: session, host: host, center: center
        )

        watcher.appeared()

        #expect(host.presentedViewController != nil)
        #expect(center.activeKey == FirstRunPageKey.songs.rawValue)
        watcher.disappeared()
        #expect(center.activeKey == FirstRunPageKey.songs.rawValue)
    }

    @Test func refusedPresentationDoesNotPersistOrSuppressSlides() async throws {
        let (suite, store) = try store()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let center = FirstRunCenter(store: store, debugMode: .normal)
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let offered = Array(FirstRunCatalog.slides(for: .songs).prefix(1))
        var refusals = 0
        var closes = 0
        #expect(center.claim(FirstRunPageKey.songs.rawValue))
        let presentation = UKFirstRunPresentation(
            page: .songs,
            slides: offered,
            session: session,
            presenter: UIViewController(),
            onClosed: { _ in closes += 1 },
            onRefused: {
                refusals += 1
                center.release(FirstRunPageKey.songs.rawValue)
            }
        )

        try await Task.sleep(for: .milliseconds(50))

        #expect(refusals == 1)
        #expect(closes == 0)
        #expect(center.activeKey == nil)
        #expect(store.load().isEmpty)
        #expect(center.closedThisSession.isEmpty)
        withExtendedLifetime(presentation) {}
    }
    #endif
}
