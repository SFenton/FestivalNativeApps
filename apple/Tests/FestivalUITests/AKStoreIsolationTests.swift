#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

@MainActor
@Suite(.serialized)
struct AKStoreIsolationTests {
    private final class Counter {
        var value = 0
    }

    private struct Host {
        let selection: AKHostedPreferences
        let stores: AKJourneyGuideStores
        let model: MacAppModel
        let controller: AKMainWindowController
        let counter: Counter

        @MainActor func remove() {
            controller.close()
            stores.remove()
            selection.removePersistentDomain(forName: selection.suiteName)
            #expect(selection.persistentDomain(forName: selection.suiteName)?.isEmpty != false)
        }
    }

    private func host(center: NotificationCenter) throws -> Host {
        let selection = try #require(AKHostedPreferences(id: UUID()))
        var completed = false
        defer { if !completed { selection.removePersistentDomain(forName: selection.suiteName) } }
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource },
                                      selectionStorage: selection, artworkSettingsStorage: selection)
        let stores = try akJourneyGuideStores(installingOn: session)
        defer { if !completed { stores.remove() } }
        let model = MacAppModel(session: session, storage: nil, preferences: stores.defaults, initial: .songs)
        let counter = Counter()
        let controller = AKMainWindowController(
            model: model, launcher: stores.launcher,
            rootFactory: { _, _ in counter.value += 1; return NSViewController() },
            windowState: { _ in (false, false) }, notificationCenter: center
        )
        completed = true
        return Host(selection: selection, stores: stores, model: model, controller: controller, counter: counter)
    }

    private func requireCleanEnvironment() throws {
        let environment = ProcessInfo.processInfo.environment
        try #require(environment["FST_DEBUG_WINDOW_SIZE"] == nil)
        try #require(environment["FST_DEBUG_FIRST_RUN"] == nil)
        try #require(environment["FST_DEBUG_WHATS_NEW"] == nil)
    }

    @Test func hostedShellStartsWithoutAutomaticSheets() throws {
        try requireCleanEnvironment()
        let center = NotificationCenter()
        let a = try host(center: center)
        defer { a.remove() }
        let b = try host(center: center)
        defer { b.remove() }
        for h in [a, b] {
            let window = try #require(h.controller.window)
            #expect(!window.isVisible)
            #expect(window.attachedSheet == nil)
            #expect(h.stores.firstRun.activeKey == nil)
            #expect(h.stores.notifications.state == .idle)
            #expect(!h.stores.launcher.pending)
            #expect(!h.stores.launcher.resolved)
        }
    }

    @Test func hostedShellNeverAutosavesItsFrame() throws {
        try requireCleanEnvironment()
        let center = NotificationCenter()
        let a = try host(center: center)
        defer { a.remove() }
        let b = try host(center: center)
        defer { b.remove() }
        let first = try #require(a.controller.window)
        let second = try #require(b.controller.window)
        #expect(first.frameAutosaveName == "")
        #expect(second.frameAutosaveName == "")
    }

    @Test func hostedShellIgnoresForeignDefaultsPosts() async throws {
        try requireCleanEnvironment()
        let center = NotificationCenter()
        let foreign = try #require(AKHostedPreferences(id: UUID()))
        defer {
            foreign.removePersistentDomain(forName: foreign.suiteName)
            #expect(foreign.persistentDomain(forName: foreign.suiteName)?.isEmpty != false)
        }
        let a = try host(center: center)
        defer { a.remove() }
        let b = try host(center: center)
        defer { b.remove() }
        let count = a.counter.value
        a.stores.defaults.set(true, forKey: "fst.settings.hideShop")
        b.stores.defaults.set(true, forKey: "fst.settings.hideShop")
        center.post(name: UserDefaults.didChangeNotification, object: foreign)
        center.post(name: UserDefaults.didChangeNotification, object: b.stores.defaults)
        try await akJourneyAwait { !b.model.navigation.visible.contains(.shop) }
        #expect(a.model.navigation.visible.contains(.shop))
        #expect(a.counter.value == count)
        center.post(name: UserDefaults.didChangeNotification, object: a.stores.defaults)
        try await akJourneyAwait { !a.model.navigation.visible.contains(.shop) }
        a.stores.defaults.set(false, forKey: "fst.settings.hideShop")
        center.post(name: UserDefaults.didChangeNotification, object: nil)
        try await akJourneyAwait { a.model.navigation.visible.contains(.shop) }
    }
}
#endif
