#if os(macOS)
import AppKit
import CryptoKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Isolated hosted fixtures

private actor AKRecoveryTransport: HTTPTransport {
    private var requests: [String] = []
    private var syncStatus = 404
    private var items: [SyncArtworkItem] = []
    private var objects: [String: Data] = [:]
    private var held = Set<String>()
    nonisolated let artworkRequests = AsyncStream<String>.makeStream()

    func paths() -> [String] { requests }

    func sync(_ status: Int, items: [SyncArtworkItem] = [], objects: [String: Data] = [:]) {
        syncStatus = status
        self.items = items
        self.objects = objects
    }

    func hold(_ sha: String) { held.insert(sha) }
    func release(_ sha: String) { held.remove(sha) }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, url.host == "127.0.0.1" else { throw FestivalAPIError.invalidResource }
        requests.append(url.path)
        switch url.path {
        case "/api/features": return HTTPResult(status: 200, data: Data(#"{"feedback":true}"#.utf8))
        case "/api/version": return HTTPResult(status: 200, data: Data(#"{"version":"fixture-2.3.4"}"#.utf8))
        case "/api/service-info":
            return HTTPResult(status: 200, data: Data(#"{"currentUpdate":{"status":"idle"}}"#.utf8))
        case "/api/sync":
            guard syncStatus == 200 else { return HTTPResult(status: syncStatus, data: Data()) }
            let version = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "appVersion" }?.value ?? "0.1.0"
            let domain: [String: Any] = [
                "schemaVersion": 1, "status": "ready", "totalCount": items.count, "readyCount": items.count,
                "reset": false, "removed": [], "items": items.map { [
                    "songId": $0.songId, "raw": $0.raw, "sha256": $0.sha256,
                    "bytes": Int($0.bytes), "contentType": $0.contentType,
                ] },
            ]
            let data = try JSONSerialization.data(withJSONObject: [
                "syncVersion": 1, "appVersion": version, "cursor": "s1.fixture",
                "domains": ["artwork": domain],
            ])
            return HTTPResult(status: 200, data: data, headers: ["Content-Type": "application/json"])
        case let path where path.hasPrefix("/api/sync/artwork/"):
            let sha = url.lastPathComponent
            artworkRequests.continuation.yield(sha)
            while held.contains(sha) {
                try await Task.sleep(for: .milliseconds(20))
            }
            guard let data = objects[sha] else { return HTTPResult(status: 404, data: Data()) }
            return HTTPResult(status: 200, data: data, headers: [
                "Content-Type": "image/png", "Content-Length": "\(data.count)",
            ])
        case let path where path.hasPrefix("/__fixture__/art/"):
            guard let sha = items.first(where: { $0.raw == path })?.sha256,
                  let data = objects[sha],
                  SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha
            else { return HTTPResult(status: 404, data: Data()) }
            return HTTPResult(status: 200, data: data, headers: ["Content-Type": "image/png"])
        default: return HTTPResult(status: 404, data: Data())
        }
    }
}

@MainActor
private final class AKRecoverySyncPolicy {
    var inputs = ArtworkSyncEngine.Inputs(sceneActive: true, pathKnown: true, pathSatisfied: true,
                                          constrained: false, expensive: false, lowPower: false)
}

@MainActor
private final class AKRecoveryNavigator: AKNavigating {
    let context: AKContext
    var settings: [(SettingsPane, SettingsTopic?)] = []
    var sheets: [NSViewController] = []
    var licenses = 0
    var pops = 0

    init(_ session: FestivalSession, preferences: UserDefaults) {
        context = AKContext(model: MacAppModel(session: session, storage: nil, preferences: preferences), navigator: nil,
                            section: .settings, surface: .settingsWindow)
        context.navigator = self
    }

    func push(_ route: AppRoute) {}
    func pop() { pops += 1 }
    func select(_ section: FestivalSection) {}
    func replaceTop(with route: AppRoute) {}
    func selectDetail(_ route: AppRoute) {}
    func closeDetail() -> Bool { false }
    func presentSheet(_ controller: NSViewController) { sheets.append(controller) }
    func dismissSheet() {}
    func openSettings(_ pane: SettingsPane, topic: SettingsTopic?) { settings.append((pane, topic)) }
    func showLicenses() { licenses += 1 }
    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor) {}
}

@MainActor
private struct AKRecoveryHost {
    let suite: String
    let preferences: UserDefaults
    let transport: AKRecoveryTransport
    let navigator: AKRecoveryNavigator
    fileprivate let diskRoot: URL?

    init(selected: Bool = false, disk: Bool = false) throws {
        suite = "fst.tests.ak-settings-recovery.pane.\(UUID().uuidString)"
        preferences = try #require(UserDefaults(suiteName: suite))
        if selected {
            preferences.set(Data(#"{"accountId":"fixture-player-1","displayName":"Fixture Player 1"}"#.utf8),
                             forKey: SelectedPlayerIdentity.storageKey)
        }
        let diskRoot = disk ? FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-tests-ak-settings-recovery-\(UUID().uuidString)") : nil
        let diskStore = diskRoot.map {
            ArtworkDiskStore(rootDirectory: $0.appendingPathComponent("Sync/Artwork/v2"))
        }
        self.diskRoot = diskRoot
        let transport = AKRecoveryTransport()
        self.transport = transport
        let api = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:8765")), transport: transport)
        let gate = ArtworkNetworkGate.open()
        gate.syncDefaults(preferences, notify: false)
        let session = FestivalSession(factory: { api }, artwork: ArtworkCache(transport: transport, diskStore: diskStore, networkGate: gate),
                                      syncStateStore: diskStore.map { SyncStateStore(rootDirectory: $0.syncRootDirectory) },
                                      selectionStorage: preferences, artworkSettingsStorage: preferences)
        navigator = AKRecoveryNavigator(session, preferences: preferences)
    }

    func pane(_ pane: SettingsPane, topic: SettingsTopic? = nil, surface: AKSurface = .settingsWindow,
              hasLicenses: Bool = true, clear: AKSettingsViewController.ClearOperation? = nil) -> AKSettingsViewController {
        AKSettingsViewController(context: navigator.context.with(surface: surface), pane: pane,
                                 topic: topic, hasLicenses: hasLicenses, preferences: preferences, clear: clear)
    }

    func close() {
        navigator.context.session.artworkSyncEngine.cancelForClear()
        preferences.removePersistentDomain(forName: suite)
        if let diskRoot { try? FileManager.default.removeItem(at: diskRoot) }
    }
}

@MainActor
private final class AKRecoveryClear {
    var requests: [AKSettingsViewController.ClearScope] = []
    var results: [Bool] = []

    func run(_ scope: AKSettingsViewController.ClearScope) async -> Bool {
        requests.append(scope)
        return results.isEmpty ? false : results.removeFirst()
    }
}

@MainActor
private func akRecoveryView(_ id: String, _ root: NSView) throws -> NSView {
    try #require(AKSettingsControls.find(id, in: root), "\(id)")
}

@MainActor
private func akRecoverySwitch(_ id: String, _ root: NSView) throws -> NSSwitch {
    let row = try akRecoveryView(id, root)
    return try #require(row.subviews.first?.subviews.compactMap { $0 as? NSSwitch }.first)
}

@MainActor
private func akRecoveryCheck(_ id: String, _ root: NSView) throws -> Bool {
    try #require(try akRecoveryView(id, root).accessibilityValue() as? NSNumber).boolValue
}

@MainActor
private func akRecoveryButton(_ title: String, _ window: NSWindow) throws -> NSButton {
    try #require(akRecoveryButtons(window.contentView ?? NSView()).first { $0.title == title }, "\(title)")
}

@MainActor
private func akRecoveryButtons(_ root: NSView) -> [NSButton] {
    ((root as? NSButton).map { [$0] } ?? []) + root.subviews.flatMap(akRecoveryButtons)
}

@MainActor
private func akRecoveryAlert(_ window: NSWindow) throws -> NSWindow {
    try #require(window.attachedSheet)
}

@MainActor
private func akRecoveryFields(_ root: NSView) -> [NSTextField] {
    ((root as? NSTextField).map { [$0] } ?? []) + root.subviews.flatMap(akRecoveryFields)
}

private func akRecoveryArtwork(_ name: String, variant: UInt8) throws -> (SyncArtworkItem, Data) {
    var data = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    data.append(variant)
    let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    return (SyncArtworkItem(songId: name, raw: "/__fixture__/art/\(name).png", sha256: sha,
                             bytes: Int64(data.count), contentType: "image/png"), data)
}

// MARK: - Native recovery journeys

@MainActor
@Suite(.serialized)
struct AKSettingsRecoveryTests {
    @Test func realSyncFaultRetryProgressAndCompletionDriveNativeAXAndStorage() async throws {
        let host = try AKRecoveryHost(disk: true)
        defer { host.close() }
        let policy = AKRecoverySyncPolicy()
        let session = host.navigator.context.session
        session.artworkSyncEngine = ArtworkSyncEngine(
            session: session, inputProvider: { policy.inputs },
            preferenceProvider: { ArtworkSettingsKey.bool(.syncEnabled, default: true, in: host.preferences) }
        )
        let engine = session.artworkSyncEngine
        let (first, firstData) = try akRecoveryArtwork("one", variant: 1)
        let (second, secondData) = try akRecoveryArtwork("two", variant: 2)
        await host.transport.sync(500, items: [first, second],
                                  objects: [first.sha256: firstData, second.sha256: secondData])
        session.reconcileArtworkPaths([first.raw, second.raw])
        let page = host.pane(.sync)
        let window = akJourneyWindow(page)
        defer { window.close() }
        let progress = try akRecoveryView("fst.settings.sync.progress", page.view)
        let bar = try #require(progress.subviews.compactMap { $0 as? NSProgressIndicator }.first)
        let storage = try akRecoveryView("fst.settings.sync-storage", page.view)
        let clear = try #require(akRecoveryView("fst.settings.sync-storage.clear", page.view) as? NSButton)
        let clearAll = try #require(akRecoveryView("fst.settings.sync.clear-all", page.view) as? AKSettingsAction)
        #expect(progress.isHidden && !clear.isAccessibilityEnabled())
        engine.refresh()
        try await akJourneyAwait {
            engine.settingsProgress.phase == .paused(.backoff) && !progress.isHiddenOrHasHiddenAncestor
                && progress.accessibilityLabel() == "Sync Paused"
        }
        #expect(progress.accessibilityRole() == .staticText)
        #expect(progress.accessibilityLabel() == "Sync Paused")
        #expect(progress.accessibilityValue() as? String == "0%, 0 of 2 covers, Some downloads didn’t finish. Sync retries automatically.")
        #expect(akRecoveryFields(progress).last?.stringValue == "0 of 2 — Some downloads didn’t finish. Sync retries automatically.")
        #expect(bar.doubleValue == 0 && !bar.isAccessibilityElement())
        #expect(akJourneyAX(page.view).filter { $0.id == "fst.settings.sync.progress" }.map(\.role) == ["AXStaticText"])
        await host.transport.hold(first.sha256)
        await host.transport.hold(second.sha256)
        await host.transport.sync(200, items: [first, second],
                                  objects: [first.sha256: firstData, second.sha256: secondData])
        var entered = Set<String>()
        let arrivals = Task { @MainActor in
            for await sha in host.transport.artworkRequests.stream {
                entered.insert(sha)
                if entered.count == 2 { break }
            }
        }
        defer { arrivals.cancel() }
        try await akJourneyAwait {
            entered == [first.sha256, second.sha256]
                && engine.settingsProgress.phase == .syncing && progress.accessibilityLabel() == "Syncing"
                && bar.doubleValue == 0
        }
        #expect(progress.accessibilityValue() as? String == "0%, 0 of 2 covers")
        #expect(akRecoveryFields(progress).last?.stringValue == "0 of 2")
        // The real coordinator throttles individual object progress to 250 ms.
        try await Task.sleep(for: .milliseconds(350))
        await host.transport.release(first.sha256)
        try await akJourneyAwait {
            engine.settingsProgress.cached == 1 && bar.doubleValue == 50
        }
        #expect(progress.accessibilityValue() as? String == "50%, 1 of 2 covers")
        #expect(akRecoveryFields(progress).last?.stringValue == "1 of 2")
        #expect(akJourneyAX(page.view).contains {
            $0.id == "fst.settings.sync.progress" && $0.value == "50%, 1 of 2 covers"
        })
        await host.transport.release(second.sha256)
        try await akJourneyAwait { engine.settingsProgress.phase == .complete && progress.isHidden }
        #expect(engine.settingsProgress.cached == 2 && engine.settingsProgress.total == 2)
        #expect(!akJourneyAX(page.view).contains { $0.id == "fst.settings.sync.progress" })
        try await akJourneyAwait { session.syncStorage.count == 2 && clear.isEnabled }
        #expect(storage.accessibilityLabel() == "Album Art Storage, 2 covers")
        #expect(storage.accessibilityValue() as? String == session.syncStorage.formatted)
        #expect(await session.artwork.isCached(sha256: first.sha256))
        #expect(await session.artwork.isCached(sha256: second.sha256))
        #expect(clear.isAccessibilityEnabled() && clearAll.isAccessibilityEnabled())
        let paths = await host.transport.paths()
        #expect(paths.filter { $0 == "/api/sync" }.count >= 2)
        #expect(paths.contains("/api/sync/artwork/\(first.sha256)"))
        #expect(paths.contains("/api/sync/artwork/\(second.sha256)"))
        #expect(window.makeFirstResponder(clearAll))
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                windowNumber: window.windowNumber, context: nil, characters: " ",
                                                charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        clearAll.keyDown(with: key)
        let confirmation = try akRecoveryAlert(window)
        #expect(try akRecoveryButton("Clear", confirmation).accessibilityIdentifier() == ClearAllSyncedDataConfirmation.confirmID)
        try akRecoveryButton("Cancel", confirmation).performClick(nil)
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(session.syncStorage.count == 2)
    }

    @Test func switchingNativeTopicsFocusesTheirControlsAndExcludesOtherTopicsInPageMode() async throws {
        let host = try AKRecoveryHost(selected: true)
        defer { host.close() }
        host.preferences.set(true, forKey: "fst.settings.enableVisualOrder")
        let owner = AKSettingsWindowController(model: host.navigator.context.model, navigator: host.navigator,
                                               preferences: host.preferences)
        let window = try #require(owner.window)
        window.setFrameAutosaveName("")
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        defer { window.orderOut(nil); window.close() }
        func awaitFocus(_ id: String, in page: AKSettingsViewController) async throws {
            let control = try akRecoverySwitch(id, page.view)
            try await akJourneyAwait { window.firstResponder === control }
        }
        owner.show(.general, topic: .accessibility)
        let general = try #require(window.contentViewController?.children.first as? AKSettingsViewController)
        try await awaitFocus("fst.settings.reduce-motion", in: general)
        owner.show(.general, topic: .leaderboard)
        let leaderboard = try #require(window.contentViewController?.children.first as? AKSettingsViewController)
        try await awaitFocus("fst.settings.experimental-ranks", in: leaderboard)
        #expect(try akRecoveryView("fst.settings.experimental-ranks", leaderboard.view).accessibilityPerformPress())
        #expect(host.preferences.bool(forKey: ExperimentalRanks.storageKey))
        owner.show(.songs, topic: .instruments)
        let instruments = try #require(window.contentViewController?.children.first as? AKSettingsViewController)
        try await awaitFocus("fst.settings.instrument.Solo_Guitar", in: instruments)
        owner.show(.songs, topic: .metadata)
        let metadata = try #require(window.contentViewController?.children.first as? AKSettingsViewController)
        try await awaitFocus("fst.settings.metadata.score", in: metadata)
        #expect(try akRecoveryView("fst.settings.metadata.score", metadata.view).isAccessibilityEnabled())
        let toolbar = try #require(window.toolbar)
        let sync = try #require(owner.toolbar(toolbar, itemForItemIdentifier: .init(SettingsPane.sync.accessibilityIdentifier),
                                              willBeInsertedIntoToolbar: false))
        #expect(NSApp.sendAction(try #require(sync.action), to: sync.target, from: sync))
        #expect(window.title == "Sync" && toolbar.selectedItemIdentifier?.rawValue == SettingsPane.sync.accessibilityIdentifier)
        owner.show(.sync, topic: .syncSettings)
        let syncPage = try #require(window.contentViewController?.children.first as? AKSettingsViewController)
        try await awaitFocus("fst.settings.sync", in: syncPage)
        #expect(try akRecoveryView("fst.settings.sync-on-cellular", syncPage.view).accessibilityRole() == .checkBox)
        #expect(try akRecoveryView("fst.settings.image-art-on-cellular", syncPage.view).accessibilityRole() == .checkBox)
        let route = try #require(AKSettingsRoutes.make(.settingsTopic(.paths),
            context: host.navigator.context.with(surface: .page), preferences: host.preferences) as? AKSettingsViewController)
        let routeWindow = akJourneyWindow(route)
        defer { routeWindow.close() }
        #expect(routeWindow.firstResponder === (try akRecoveryView("fst.settings.path-default-view", route.view)))
        #expect(AKSettingsControls.find("fst.settings.filter-invalid-scores", in: route.view) == nil)
        #expect(AKSettingsControls.find("fst.settings.reduce-motion", in: route.view) == nil)
        #expect(akJourneyAX(route.view).contains { $0.id == "fst.settings.path-default-view" && $0.role == "AXPopUpButton" })
        let order = try #require(AKSettingsRoutes.make(.settingsTopic(.songRowOrder),
            context: host.navigator.context.with(surface: .page), preferences: host.preferences) as? AKSettingsViewController)
        let orderWindow = akJourneyWindow(order)
        defer { orderWindow.close() }
        let row = try akRecoveryView("fst.settings.song-row-order.score", order.view)
        #expect(orderWindow.firstResponder === row)
        #expect(akJourneyAX(order.view).contains { $0.id == "fst.settings.song-row-order.score" && $0.value == "1 of 8" })
        #expect(AKSettingsControls.find("fst.settings.metadata.score", in: order.view) == nil)
    }

    @Test func resetCancellationPreservesAndConfirmationRestoresOnlyTheIsolatedSettings() async throws {
        let host = try AKRecoveryHost(selected: true)
        defer { host.close() }
        host.preferences.set(true, forKey: "fst.accessibility.reduceMotion")
        host.preferences.set(true, forKey: "fst.settings.hideShop")
        host.preferences.set("keep", forKey: "fixture.unrelated")
        let page = host.pane(.general)
        let window = akJourneyWindow(page)
        defer { window.close() }
        let reset = try akRecoveryView("fst.settings.reset", page.view)
        #expect(reset.accessibilityRole() == .button && reset.accessibilityLabel() == "Reset App Settings")
        #expect(try akRecoveryCheck("fst.settings.reduce-motion", page.view))
        #expect(reset.accessibilityPerformPress())
        let cancellation = try akRecoveryAlert(window)
        #expect(cancellation.sheetParent === window)
        #expect(try akRecoveryButton("Reset App Settings", cancellation).hasDestructiveAction)
        try akRecoveryButton("Cancel", cancellation).performClick(nil)
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(host.preferences.bool(forKey: "fst.accessibility.reduceMotion"))
        #expect(host.preferences.bool(forKey: "fst.settings.hideShop"))
        #expect(try akRecoveryCheck("fst.settings.reduce-motion", page.view))
        #expect(reset.accessibilityPerformPress())
        let restoration = try akRecoveryAlert(window)
        try akRecoveryButton("Reset App Settings", restoration).performClick(nil)
        try await akJourneyAwait { !host.preferences.bool(forKey: "fst.accessibility.reduceMotion") }
        #expect(!host.preferences.bool(forKey: "fst.settings.hideShop"))
        #expect(host.preferences.string(forKey: "fixture.unrelated") == "keep")
        #expect(host.navigator.context.session.selectedPlayer?.accountId == "fixture-player-1")
        #expect(try akRecoveryCheck("fst.settings.reduce-motion", page.view) == false)
        #expect(try akRecoveryCheck("fst.settings.hide-shop", page.view) == false)
        #expect(window.firstResponder === reset)
        #expect(akJourneyAX(page.view).contains {
            $0.id == "fst.settings.reset" && $0.role == "AXButton" && $0.name == "Reset App Settings"
        })
    }

    @Test func albumArtCancellationKeepsItsKnobAndConfirmationRestoresItWithoutClearing() async throws {
        let host = try AKRecoveryHost()
        defer { host.close() }
        host.preferences.set(true, forKey: "fst.settings.syncEnabled")
        let page = host.pane(.sync)
        let window = akJourneyWindow(page)
        defer { window.close() }
        let sync = try akRecoveryView("fst.settings.sync", page.view)
        let knob = try akRecoverySwitch("fst.settings.sync", page.view)
        #expect(sync.accessibilityRole() == .checkBox && sync.accessibilityLabel() == "Album Art Sync")
        #expect(knob.state == .on && !knob.isAccessibilityElement())
        #expect(sync.accessibilityPerformPress())
        let cancellation = try akRecoveryAlert(window)
        #expect(try akRecoveryButton("Turn Off", cancellation).accessibilityIdentifier() == DisableAlbumArtSyncConfirmation.confirmID)
        #expect(try akRecoveryButton("Cancel", cancellation).accessibilityIdentifier() == DisableAlbumArtSyncConfirmation.cancelID)
        #expect(knob.state == .on)
        #expect(try akRecoveryCheck("fst.settings.sync", page.view))
        try akRecoveryButton("Cancel", cancellation).performClick(nil)
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(host.preferences.bool(forKey: "fst.settings.syncEnabled"))
        #expect(knob.state == .on)
        #expect(try akRecoveryCheck("fst.settings.sync", page.view))
        #expect(window.firstResponder === knob)
        #expect(sync.accessibilityPerformPress())
        let confirmation = try akRecoveryAlert(window)
        try akRecoveryButton("Turn Off", confirmation).performClick(nil)
        try await akJourneyAwait { !host.preferences.bool(forKey: "fst.settings.syncEnabled") }
        #expect(knob.state == .off)
        #expect(try akRecoveryCheck("fst.settings.sync", page.view) == false)
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.settings.sync" && $0.value == "0" })
        #expect(sync.accessibilityPerformPress())
        #expect(host.preferences.bool(forKey: "fst.settings.syncEnabled"))
        #expect(knob.state == .on && window.attachedSheet == nil)
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.settings.sync" && $0.value == "1" })
    }

    @Test func clearArtworkAndClearAllCancelThenRestoreTheirStorageAndAXState() async throws {
        let host = try AKRecoveryHost()
        defer { host.close() }
        host.preferences.set(false, forKey: "fst.settings.syncEnabled")
        let page = host.pane(.sync)
        let window = akJourneyWindow(page)
        defer { window.close() }
        let storage = try akRecoveryView("fst.settings.sync-storage", page.view)
        let clear = try #require(akRecoveryView("fst.settings.sync-storage.clear", page.view) as? NSButton)
        let clearAll = try akRecoveryView("fst.settings.sync.clear-all", page.view)
        #expect(!clear.isEnabled && clearAll.isAccessibilityEnabled())
        host.navigator.context.session.syncStorage.publishNow(.init(bytes: 4096, count: 2, generation: 1))
        try await akJourneyAwait { clear.isEnabled }
        #expect(storage.accessibilityLabel() == "Album Art Storage, 2 covers")
        #expect(storage.accessibilityValue() as? String == host.navigator.context.session.syncStorage.formatted)
        #expect(clear.bounds.width >= 28 && clear.bounds.height >= 28)
        try akJourneyPress(clear)
        let artworkCancellation = try akRecoveryAlert(window)
        #expect(try akRecoveryButton("Cancel", artworkCancellation).accessibilityIdentifier() == ClearSyncedDataConfirmation.cancelID)
        #expect(try akRecoveryButton("Clear", artworkCancellation).accessibilityIdentifier() == ClearSyncedDataConfirmation.confirmID)
        try akRecoveryButton("Cancel", artworkCancellation).performClick(nil)
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(host.navigator.context.session.syncStorage.bytes == 4096 && clear.isEnabled)
        #expect(window.firstResponder === clear)
        #expect(clearAll.accessibilityPerformPress())
        let allCancellation = try akRecoveryAlert(window)
        #expect(try akRecoveryButton("Cancel", allCancellation).accessibilityIdentifier() == ClearAllSyncedDataConfirmation.cancelID)
        #expect(try akRecoveryButton("Clear", allCancellation).accessibilityIdentifier() == ClearAllSyncedDataConfirmation.confirmID)
        try akRecoveryButton("Cancel", allCancellation).performClick(nil)
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(host.navigator.context.session.syncStorage.bytes == 4096 && clearAll.isAccessibilityEnabled())
        #expect(window.firstResponder === clearAll)
        try akJourneyPress(clear)
        let artworkConfirmation = try akRecoveryAlert(window)
        try akRecoveryButton("Clear", artworkConfirmation).performClick(nil)
        try await akJourneyAwait {
            window.firstResponder === storage && clearAll.isAccessibilityEnabled()
                && storage.accessibilityValue() as? String == "0 KB"
        }
        #expect(host.navigator.context.session.syncStorage.bytes == 0 && !clear.isEnabled)
        #expect(storage.accessibilityLabel() == "Album Art Storage")
        #expect(storage.accessibilityValue() as? String == "0 KB")
        #expect(window.firstResponder === storage && clearAll.isAccessibilityEnabled())
        host.navigator.context.session.syncStorage.publishNow(.init(bytes: 2048, count: 1, generation: 2))
        try await akJourneyAwait { clear.isEnabled }
        #expect(clearAll.accessibilityPerformPress())
        let allConfirmation = try akRecoveryAlert(window)
        try akRecoveryButton("Clear", allConfirmation).performClick(nil)
        try await akJourneyAwait {
            window.firstResponder === clearAll && clearAll.isAccessibilityEnabled()
                && storage.accessibilityValue() as? String == "0 KB"
        }
        #expect(host.navigator.context.session.syncStorage.bytes == 0 && !clear.isEnabled)
        #expect(window.firstResponder === clearAll && clearAll.isAccessibilityEnabled())
        #expect(storage.accessibilityValue() as? String == "0 KB")
    }

    @Test func failedClearOperationsExposeIndependentVisibleAXRecoveryAndRetryWithoutDeleting() async throws {
        let host = try AKRecoveryHost()
        defer { host.close() }
        host.preferences.set(false, forKey: "fst.settings.syncEnabled")
        let clear = AKRecoveryClear()
        clear.results = [false, false, false, true]
        let page = host.pane(.sync, clear: { await clear.run($0) })
        let window = akJourneyWindow(page)
        defer { window.close() }
        host.navigator.context.session.syncStorage.publishNow(.init(bytes: 4096, count: 2, generation: 1))
        try await akJourneyAwait { (AKSettingsControls.find("fst.settings.sync-storage.clear", in: page.view) as? NSButton)?.isEnabled == true }
        let artwork = try #require(akRecoveryView("fst.settings.sync-storage.clear", page.view) as? NSButton)
        let all = try akRecoveryView("fst.settings.sync.clear-all", page.view)
        let artworkError = try akRecoveryView("fst.settings.sync-storage.error", page.view)
        let artworkRetry = try akRecoveryView("fst.settings.sync-storage.retry", page.view)
        let allError = try akRecoveryView("fst.settings.sync.clear-all.error", page.view)
        let allRetry = try akRecoveryView("fst.settings.sync.clear-all.retry", page.view)
        #expect(artworkError.isHiddenOrHasHiddenAncestor && artworkRetry.isHiddenOrHasHiddenAncestor)
        #expect(allError.isHiddenOrHasHiddenAncestor && allRetry.isHiddenOrHasHiddenAncestor)
        #expect(!akJourneyAX(page.view).contains { $0.id == "fst.settings.sync-storage.error" || $0.id == "fst.settings.sync.clear-all.error" })
        try akJourneyPress(artwork)
        let artworkConfirmation = try akRecoveryAlert(window)
        try akRecoveryButton("Clear", artworkConfirmation).performClick(nil)
        try await akJourneyAwait { !artworkError.isHiddenOrHasHiddenAncestor }
        #expect(clear.requests == [.artwork])
        #expect(artworkError.accessibilityRole() == .staticText)
        #expect(artworkError.accessibilityLabel() == "Couldn’t clear album art. Try again.")
        #expect(artworkRetry.accessibilityRole() == .button && artworkRetry.accessibilityLabel() == "Retry")
        #expect(artworkRetry.isAccessibilityEnabled())
        #expect(artworkRetry.bounds.height >= 28)
        #expect(host.navigator.context.session.syncStorage.bytes == 4096)
        let ids = akJourneyAX(page.view).map(\.id)
        let storageIndex = try #require(ids.firstIndex(of: "fst.settings.sync-storage"))
        let clearIndex = try #require(ids.firstIndex(of: "fst.settings.sync-storage.clear"))
        let errorIndex = try #require(ids.firstIndex(of: "fst.settings.sync-storage.error"))
        let retryIndex = try #require(ids.firstIndex(of: "fst.settings.sync-storage.retry"))
        #expect(storageIndex < clearIndex && clearIndex < errorIndex && errorIndex < retryIndex)
        let bounds = artworkError.convert(artworkError.bounds, to: page.view)
        page.view.layoutSubtreeIfNeeded()
        page.view.displayIfNeeded()
        let image = try nativeHostedCache(page.view, in: bounds)
        var bright = 0
        nativeHostedForEachSample(image) { red, green, blue in
            if max(red, max(green, blue)) > 0.6 { bright += 1 }
        }
        #expect(bright > 0)
        #expect(all.accessibilityPerformPress())
        let allConfirmation = try akRecoveryAlert(window)
        try akRecoveryButton("Clear", allConfirmation).performClick(nil)
        try await akJourneyAwait { !allError.isHiddenOrHasHiddenAncestor }
        #expect(clear.requests == [.artwork, .all])
        #expect(!artworkError.isHiddenOrHasHiddenAncestor && artworkRetry.isAccessibilityEnabled())
        #expect(allError.accessibilityLabel() == "Couldn’t clear all synced data. Try again.")
        #expect(allRetry.accessibilityRole() == .button && allRetry.accessibilityLabel() == "Retry")
        #expect(allRetry.isAccessibilityEnabled())
        let allIDs = akJourneyAX(page.view).map(\.id)
        let allIndex = try #require(allIDs.firstIndex(of: "fst.settings.sync.clear-all"))
        let allErrorIndex = try #require(allIDs.firstIndex(of: "fst.settings.sync.clear-all.error"))
        let allRetryIndex = try #require(allIDs.firstIndex(of: "fst.settings.sync.clear-all.retry"))
        #expect(allIndex < allErrorIndex && allErrorIndex < allRetryIndex)
        #expect(artworkRetry.accessibilityPerformPress())
        let retryCancellation = try akRecoveryAlert(window)
        try akRecoveryButton("Cancel", retryCancellation).performClick(nil)
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(clear.requests == [.artwork, .all] && !artworkError.isHiddenOrHasHiddenAncestor)
        #expect(window.firstResponder === artworkRetry)
        #expect(artworkRetry.accessibilityPerformPress())
        let retryConfirmation = try akRecoveryAlert(window)
        try akRecoveryButton("Clear", retryConfirmation).performClick(nil)
        try await akJourneyAwait { clear.requests.count == 3 && artworkRetry.isAccessibilityEnabled() }
        #expect(!artworkError.isHiddenOrHasHiddenAncestor && artworkRetry.isAccessibilityEnabled())
        #expect(window.firstResponder === artworkRetry)
        #expect(allRetry.accessibilityPerformPress())
        let allRetryConfirmation = try akRecoveryAlert(window)
        try akRecoveryButton("Clear", allRetryConfirmation).performClick(nil)
        try await akJourneyAwait { allError.isHiddenOrHasHiddenAncestor && artworkError.isHiddenOrHasHiddenAncestor }
        #expect(clear.requests == [.artwork, .all, .artwork, .all])
        #expect(allRetry.isHiddenOrHasHiddenAncestor && artworkRetry.isHiddenOrHasHiddenAncestor)
        #expect(!akJourneyAX(page.view).contains { $0.id == "fst.settings.sync.clear-all.error" || $0.id == "fst.settings.sync-storage.error" })
        #expect(host.navigator.context.session.syncStorage.bytes == 4096)
        #expect(window.firstResponder === all)
    }

    @Test func artworkRetryRemainsAvailableAtZeroAfterAnIsolatedFailure() async throws {
        let host = try AKRecoveryHost()
        defer { host.close() }
        let clear = AKRecoveryClear()
        let page = host.pane(.sync, clear: { await clear.run($0) })
        let window = akJourneyWindow(page)
        defer { window.close() }
        let artwork = try #require(akRecoveryView("fst.settings.sync-storage.clear", page.view) as? NSButton)
        let error = try akRecoveryView("fst.settings.sync-storage.error", page.view)
        let retry = try akRecoveryView("fst.settings.sync-storage.retry", page.view)
        host.navigator.context.session.syncStorage.publishNow(.init(bytes: 1024, count: 1, generation: 1))
        try await akJourneyAwait { artwork.isEnabled }
        try akJourneyPress(artwork)
        let confirmation = try akRecoveryAlert(window)
        try akRecoveryButton("Clear", confirmation).performClick(nil)
        try await akJourneyAwait { !error.isHiddenOrHasHiddenAncestor }
        host.navigator.context.session.syncStorage.publishNow(.init(bytes: 0, count: 0, generation: 2))
        try await akJourneyAwait { !artwork.isEnabled }
        #expect(retry.isAccessibilityEnabled() && !retry.isHiddenOrHasHiddenAncestor)
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.settings.sync-storage.retry" && $0.role == "AXButton" && $0.enabled })
        #expect(retry.accessibilityPerformPress())
        let retryConfirmation = try akRecoveryAlert(window)
        try akRecoveryButton("Cancel", retryConfirmation).performClick(nil)
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(clear.requests == [.artwork] && !error.isHiddenOrHasHiddenAncestor)
        #expect(window.firstResponder === retry)
    }

    @Test func pathsChoiceSliderReorderAndTopicFocusKeepNativeAXAndIsolatedValues() throws {
        let host = try AKRecoveryHost()
        defer { host.close() }
        let page = host.pane(.paths, topic: .paths)
        let window = akJourneyWindow(page)
        defer { window.close() }
        let choice = try #require(akRecoveryView("fst.settings.path-default-view", page.view) as? NSPopUpButton)
        choice.selectItem(at: 1)
        #expect(NSApp.sendAction(try #require(choice.action), to: choice.target, from: choice))
        #expect(host.preferences.string(forKey: "fst.settings.pathDefaultView") == PathDisplayMode.allCases[1].rawValue)
        #expect(choice.accessibilityValue() as? String == PathDisplayMode.allCases[1].label)
        let list = try #require(akRecoveryView("fst.settings.path-column-order", page.view) as? AKSettingsReorder)
        let original: [PathColumnKey] = SettingsOrder.decode("")
        let row = try #require(list.arrangedSubviews.first)
        let move = try #require(row.accessibilityCustomActions()?.first { $0.name == "Move Down" })
        #expect(move.handler?() == true)
        #expect(SettingsOrder.decode(host.preferences.string(forKey: "fst.settings.pathColumnOrder") ?? "") as [PathColumnKey]
                == SettingsReorder.moved(original, from: 0, to: 1))
        #expect(list.arrangedSubviews[1] === row)
        let invalid = try akRecoveryView("fst.settings.filter-invalid-scores", page.view)
        #expect(invalid.accessibilityPerformPress())
        let slider = try #require(akRecoveryView("fst.settings.leeway", page.view) as? NSSlider)
        #expect(!slider.isHidden && slider.accessibilityRole() == .slider)
        slider.doubleValue = 2.5
        #expect(NSApp.sendAction(try #require(slider.action), to: slider.target, from: slider))
        #expect(host.preferences.double(forKey: "fst.settings.leeway") == 2.5)
        #expect(slider.accessibilityValue() as? String == ScoreFormatting.leeway(2.5))
        let explanation = try akRecoveryView("fst.settings.leeway.explanation", page.view)
        #expect(akRecoveryFields(explanation).first?.stringValue == "Maximum Score Leeway: +2.5%")
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.settings.leeway" && $0.role == "AXSlider" && $0.value == "+2.5%" })
    }

    @Test func nativeAboutActionsAndFeedbackUseOnlyTheFixtureAndKeepTheirFocus() async throws {
        let host = try AKRecoveryHost()
        defer { host.close() }
        let general = host.pane(.general)
        let generalWindow = akJourneyWindow(general)
        defer { generalWindow.close() }
        let bug = try akRecoveryView("fst.settings.feedback.bug", general.view)
        try await akJourneyAwait { !bug.isHiddenOrHasHiddenAncestor }
        #expect(bug.accessibilityLabel() == "Report an Issue" && bug.accessibilityRole() == .button)
        #expect(bug.accessibilityPerformPress())
        let sheet = try akRecoveryAlert(generalWindow)
        #expect(sheet.contentViewController is AKSettingsFeedbackController)
        let cancel = try akRecoveryButton("Cancel", sheet)
        cancel.performClick(nil)
        try await akJourneyAwait { generalWindow.attachedSheet == nil }
        let about = host.pane(.about)
        let aboutWindow = akJourneyWindow(about)
        defer { aboutWindow.close() }
        try await akJourneyAwait { (AKSettingsControls.find("fst.settings.service-version", in: about.view)?.accessibilityValue() as? String) == "fixture-2.3.4" }
        #expect(try akRecoveryView("fst.settings.whats-new", about.view).accessibilityPerformPress())
        #expect(host.navigator.sheets.last is AKWhatsNewSheetController)
        #expect(try akRecoveryView("fst.settings.licenses", about.view).accessibilityPerformPress())
        #expect(host.navigator.licenses == 1)
        #expect(try akRecoveryView("fst.settings.privacy-policy", about.view).accessibilityPerformPress())
        #expect(host.navigator.sheets.last is AKPrivacyController)
        let paths = await host.transport.paths()
        #expect(paths.contains("/api/features") && paths.contains("/api/version"))
        #expect(!paths.contains { $0.hasPrefix("/api/feedback") })
    }

    @Test func windowToolbarRestoreCachingTopicsAndLicensesNeverWriteRealDefaults() throws {
        let host = try AKRecoveryHost()
        defer { host.close() }
        host.preferences.set(SettingsPane.paths.rawValue, forKey: SettingsPane.storageKey)
        host.preferences.set(true, forKey: "fst.settings.hideShop")
        let owner = AKSettingsWindowController(model: host.navigator.context.model, navigator: host.navigator,
                                               preferences: host.preferences)
        let window = try #require(owner.window)
        window.setFrameAutosaveName("")
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        defer { window.orderOut(nil); window.close() }
        #expect(owner.selected == .paths)
        let toolbar = try #require(window.toolbar)
        let identifiers = SettingsPane.allCases.map(\.accessibilityIdentifier)
        #expect(owner.toolbarDefaultItemIdentifiers(toolbar).map(\.rawValue) == identifiers)
        #expect(owner.toolbarAllowedItemIdentifiers(toolbar).map(\.rawValue) == identifiers)
        #expect(owner.toolbarSelectableItemIdentifiers(toolbar).map(\.rawValue) == identifiers)
        #expect(owner.toolbar(toolbar, itemForItemIdentifier: .init("fst.settings.pane.invalid"), willBeInsertedIntoToolbar: false) == nil)
        for pane in SettingsPane.allCases {
            let item = try #require(owner.toolbar(toolbar, itemForItemIdentifier: .init(pane.accessibilityIdentifier), willBeInsertedIntoToolbar: false))
            #expect(item.label == pane.title && item.paletteLabel == pane.title)
            #expect(item.image != nil && item.target as? AKSettingsWindowController === owner)
            #expect(item.action != nil)
        }
        owner.show(.general)
        let general = try #require(window.contentViewController?.children.first as? AKSettingsViewController)
        #expect(general.pane == .general && window.title == "General")
        #expect(try akRecoveryCheck("fst.settings.hide-shop", general.view))
        #expect(toolbar.selectedItemIdentifier?.rawValue == SettingsPane.general.accessibilityIdentifier)
        #expect(host.preferences.string(forKey: SettingsPane.storageKey) == SettingsPane.general.rawValue)
        owner.show(.songs)
        let songs = try #require(window.contentViewController?.children.first as? AKSettingsViewController)
        #expect(songs.pane == .songs && window.title == "Songs")
        owner.show(.general)
        #expect(window.contentViewController?.children.first === general)
        owner.show(.paths, topic: .paths)
        let paths = try #require(window.contentViewController?.children.first as? AKSettingsViewController)
        #expect(paths.pane == .paths && paths.title == SettingsTopic.paths.pageTitle && window.title == "Paths")
        #expect(AKSettingsControls.find("fst.settings.path-default-view", in: paths.view) != nil)
        #expect(AKSettingsControls.find("fst.settings.reduce-motion", in: paths.view) == nil)
        let item = try #require(owner.toolbar(toolbar, itemForItemIdentifier: .init(SettingsPane.sync.accessibilityIdentifier), willBeInsertedIntoToolbar: false))
        #expect(NSApp.sendAction(try #require(item.action), to: item.target, from: item))
        #expect(window.contentViewController?.children.first is AKSettingsViewController)
        #expect(window.title == "Sync" && host.preferences.string(forKey: SettingsPane.storageKey) == SettingsPane.sync.rawValue)
        let invalid = NSToolbarItem(itemIdentifier: .init("fst.settings.pane.invalid"))
        #expect(NSApp.sendAction(try #require(item.action), to: item.target, from: invalid))
        #expect(window.title == "Sync")
        owner.showLicenses()
        let licenses = try #require(window.contentViewController?.children.first as? AKLicensesController)
        #expect(window.title == "Licenses" && toolbar.selectedItemIdentifier?.rawValue == SettingsPane.about.accessibilityIdentifier)
        #expect(try akRecoveryView("fst.settings.licenses.back", licenses.view).accessibilityPerformPress())
        #expect(host.navigator.settings.last?.0 == .about)
        owner.show(.about)
        #expect(window.contentViewController?.children.first is AKSettingsViewController)
        #expect(window.title == "About" && host.preferences.string(forKey: SettingsPane.storageKey) == SettingsPane.about.rawValue)
    }
}

// MARK: - Artwork storage and clear

@MainActor
private final class AKClearPlaybackBox {
    var value: AKBackgroundHost.Playback
    init(mayFetch: Bool) {
        value = .init(active: true, pathKnown: true, pathSatisfied: true, constrained: false,
                      reduceMotion: true, lowPower: false, mayFetch: mayFetch)
    }
}

@MainActor
private func akClearBackdrop(
    session: FestivalSession, defaults: UserDefaults, mayFetch: Bool = false
) -> (AKBackgroundHost, NSWindow) {
    precondition(defaults !== UserDefaults.standard)
    let controller = NSViewController()
    controller.view = NSView()
    let box = AKClearPlaybackBox(mayFetch: mayFetch)
    let backdrop = AKBackgroundHost(session: session, defaults: defaults, playback: { _ in box.value })
    AKLayout.pin(backdrop, in: controller.view)
    return (backdrop, akJourneyWindow(controller, size: CGSize(width: 300, height: 300)))
}

@MainActor
private func akClearAssertIsolation(_ backdrop: AKBackgroundHost, page: NSView) {
    #expect(!NSApp.isActive)
    for window in NSApp.windows {
        #expect(!window.isVisible || NSScreen.screens.allSatisfy { !window.frame.intersects($0.frame) })
    }
    #expect(akJourneyReachableAX(backdrop).isEmpty)
    #expect(backdrop.hitTest(.zero) == nil)
    let nodes = akJourneyReachableAX(page)
    #expect(!nodes.isEmpty)
    #expect(!nodes.contains { $0.id.hasPrefix("fst.shell.artwork-background") })
}

@MainActor
private func akClearButton(_ id: String, _ sheet: NSWindow) throws -> NSButton {
    try #require(akRecoveryButtons(sheet.contentView ?? NSView()).first {
        $0.accessibilityIdentifier() == id
    }, "\(id)")
}

@MainActor
private func akClearSeed(_ host: AKRecoveryHost, item: SyncArtworkItem, data: Data) async throws {
    let session = host.navigator.context.session
    await host.transport.sync(200, items: [item], objects: [item.sha256: data])
    session.reconcileArtworkPaths([item.raw])
    let url = try #require(try session.client().artworkURL(item.raw))
    _ = try await session.artwork.load(url, raw: item.raw)
    try #require(await session.artwork.isCached(sha256: item.sha256))
    await session.artwork.flushPersistence()
    await session.artwork.clearMemory()
    try await akJourneyAwait { session.syncStorage.count == 1 }
}

@MainActor
private func akClearMount(_ host: AKRecoveryHost, raw: String, mayFetch: Bool = false) async throws
    -> (AKBackgroundHost, NSWindow, CALayer) {
    let session = host.navigator.context.session
    session.reconcileArtworkPaths([raw])
    session.backgroundCoordinator.appear(UUID(), mode: .song(raw), visible: true)
    let (backdrop, window) = akClearBackdrop(session: session, defaults: host.preferences, mayFetch: mayFetch)
    let layer = try #require(backdrop.layer)
    try await akJourneyAwait { akMountedArtwork(layer) != nil }
    return (backdrop, window, try #require(akMountedArtwork(layer)))
}

@MainActor
private func akClearDisable(_ page: AKSettingsViewController, window: NSWindow, session: FestivalSession) async throws {
    #expect(try akRecoveryView("fst.settings.sync", page.view).accessibilityPerformPress())
    let sheet = try akRecoveryAlert(window)
    try akClearButton(DisableAlbumArtSyncConfirmation.confirmID, sheet).performClick(nil)
    try await akJourneyAwait { !session.artworkSyncWritesEnabled && window.attachedSheet == nil }
    for _ in 0..<100 {
        if await !session.artwork.writesEnabled { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(await !session.artwork.writesEnabled)
}

@MainActor
private func akClearFlush(_ session: FestivalSession) throws -> AKTerminationFlush {
    var outcomes: [AKTerminationFlush] = []
    let started = ContinuousClock.now
    let deadline = Date().addingTimeInterval(2)
    AKApplicationDelegate.flushBeforeTermination(
        flush: AKApplicationDelegate.artworkFlush(for: session), deadline: .seconds(1)
    ) { outcome in
        #expect(Thread.isMainThread)
        outcomes.append(outcome)
    }
    while outcomes.isEmpty && Date() < deadline {
        _ = RunLoop.main.run(mode: .modalPanel, before: Date().addingTimeInterval(0.02))
    }
    #expect(outcomes.count == 1)
    if outcomes.first == .flushed { #expect(started.duration(to: .now) < .seconds(1)) }
    return try #require(outcomes.first)
}

@MainActor
@Suite(.serialized, .disabled("ArtworkNetworkGate initialization reads standard defaults and may post a global notification"))
struct AKArtworkBackgroundClearTests {
    @Test(.timeLimit(.minutes(2)))
    func bareSessionNeverCreatesDiskStorage() async throws {
        let host = try AKRecoveryHost()
        defer { host.close() }
        let session = host.navigator.context.session
        #expect(!session.artwork.hasDiskStore && host.diskRoot == nil)
        let (item, data) = try akRecoveryArtwork("bare", variant: 20)
        await host.transport.sync(200, items: [item], objects: [item.sha256: data])
        let (backdrop, artWindow, _) = try await akClearMount(host, raw: item.raw, mayFetch: true)
        defer { artWindow.close() }
        let page = host.pane(.sync)
        let window = akJourneyWindow(page)
        defer { window.close() }
        let snapshot = await session.artwork.storageSnapshot()
        #expect(snapshot.count == 0 && snapshot.bytes == 0)
        #expect(!session.artwork.hasDiskStore)
        akClearAssertIsolation(backdrop, page: page.view)
    }

    @Test(.timeLimit(.minutes(2)))
    func diskReadRemainsVisibleAfterDisablingSync() async throws {
        let host = try AKRecoveryHost(disk: true)
        defer { host.close() }
        let session = host.navigator.context.session
        let (item, data) = try akRecoveryArtwork("disk", variant: 21)
        try await akClearSeed(host, item: item, data: data)
        let before = await host.transport.paths().filter { $0.hasPrefix("/__fixture__/art/") }.count
        let (backdrop, artWindow, cover) = try await akClearMount(host, raw: item.raw)
        defer { artWindow.close() }
        let page = host.pane(.sync)
        let window = akJourneyWindow(page)
        defer { window.close() }
        #expect(session.artworkSource(raw: item.raw) == .disk)
        let snapshot = await session.artwork.storageSnapshot()
        try await akClearDisable(page, window: window, session: session)
        let after = await session.artwork.storageSnapshot()
        #expect(snapshot.count == after.count && snapshot.bytes == after.bytes)
        #expect(cover.contents != nil)
        #expect(await host.transport.paths().filter { $0.hasPrefix("/__fixture__/art/") }.count == before)
        akClearAssertIsolation(backdrop, page: page.view)
    }

    @Test(.timeLimit(.minutes(2)))
    func disabledSyncFetchesIntoMemoryWithoutWritingDisk() async throws {
        let host = try AKRecoveryHost(disk: true)
        defer { host.close() }
        let session = host.navigator.context.session
        let page = host.pane(.sync)
        let window = akJourneyWindow(page)
        defer { window.close() }
        try await akClearDisable(page, window: window, session: session)
        let (item, data) = try akRecoveryArtwork("memory", variant: 22)
        await host.transport.sync(200, items: [item], objects: [item.sha256: data])
        let root = try #require(host.diskRoot).appendingPathComponent("Sync/Artwork/v2")
        let manifest = root.appendingPathComponent("manifest.json")
        let before = try? Data(contentsOf: manifest)
        let beforeDate = try? manifest.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let storage = await session.artwork.storageSnapshot()
        let (backdrop, artWindow, cover) = try await akClearMount(host, raw: item.raw, mayFetch: true)
        defer { artWindow.close() }
        let url = try #require(try session.client().artworkURL(item.raw))
        let payload = try await session.artwork.load(url, raw: item.raw, allowNetwork: false)
        #expect(payload.source == .memory && payload.data == data && cover.contents != nil)
        let after = await session.artwork.storageSnapshot()
        #expect(storage.count == after.count && storage.bytes == after.bytes)
        #expect((try? Data(contentsOf: manifest)) == before)
        #expect((try? manifest.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) == beforeDate)
        #expect(await host.transport.paths().filter { $0 == item.raw }.count == 1)
        akClearAssertIsolation(backdrop, page: page.view)
    }

    @Test(.timeLimit(.minutes(2)), arguments: [false, true])
    func cancelBothClearActionsPreservesArtAndFocus(enabled: Bool) async throws {
        let host = try AKRecoveryHost(disk: true)
        defer { host.close() }
        let session = host.navigator.context.session
        let (item, data) = try akRecoveryArtwork("cancel", variant: 23)
        try await akClearSeed(host, item: item, data: data)
        let (backdrop, artWindow, cover) = try await akClearMount(host, raw: item.raw)
        defer { artWindow.close() }
        let page = host.pane(.sync)
        let window = akJourneyWindow(page)
        defer { window.close() }
        if !enabled { try await akClearDisable(page, window: window, session: session) }
        var announcements: [String] = []
        page.announce = { _, message in announcements.append(message) }
        let root = try #require(host.diskRoot).appendingPathComponent("Sync/Artwork/v2")
        let manifest = root.appendingPathComponent("manifest.json")
        let before = try Data(contentsOf: manifest)
        let inode = try #require(FileManager.default.attributesOfItem(atPath: root.path)[.systemFileNumber] as? NSNumber)
        let contents = try #require(cover.contents as AnyObject?)
        let storage = await session.artwork.storageSnapshot()
        for (id, cancel) in [
            ("fst.settings.sync-storage.clear", ClearSyncedDataConfirmation.cancelID),
            ("fst.settings.sync.clear-all", ClearAllSyncedDataConfirmation.cancelID),
        ] {
            let control = try akRecoveryView(id, page.view)
            #expect(control.accessibilityPerformPress())
            try akClearButton(cancel, akRecoveryAlert(window)).performClick(nil)
            try await akJourneyAwait { window.attachedSheet == nil && window.firstResponder === control }
            #expect((cover.contents as AnyObject?) === contents)
            #expect(try Data(contentsOf: manifest) == before)
            #expect(try FileManager.default.attributesOfItem(atPath: root.path)[.systemFileNumber] as? NSNumber == inode)
        }
        let after = await session.artwork.storageSnapshot()
        #expect(storage.bytes == after.bytes && storage.count == after.count)
        #expect(announcements.isEmpty)
        akClearAssertIsolation(backdrop, page: page.view)
    }

    @Test(.timeLimit(.minutes(2)), arguments: [false, true], [false, true])
    func confirmedClearPreservesMountedPixels(enabled: Bool, all: Bool) async throws {
        let host = try AKRecoveryHost(disk: true)
        defer { host.close() }
        let session = host.navigator.context.session
        let policy = AKRecoverySyncPolicy()
        session.artworkSyncEngine = ArtworkSyncEngine(
            session: session, inputProvider: { policy.inputs },
            preferenceProvider: { ArtworkSettingsKey.bool(.syncEnabled, default: true, in: host.preferences) }
        )
        let (item, data) = try akRecoveryArtwork("clear", variant: 24)
        try await akClearSeed(host, item: item, data: data)
        let (backdrop, artWindow, cover) = try await akClearMount(host, raw: item.raw)
        defer { artWindow.close() }
        let page = host.pane(.sync)
        let window = akJourneyWindow(page)
        defer { window.close() }
        if !enabled { try await akClearDisable(page, window: window, session: session) }
        await host.transport.sync(200)
        let beforePaths = await host.transport.paths()
        let beforeArt = beforePaths.filter { $0.hasPrefix("/__fixture__/art/") || $0.hasPrefix("/api/sync/artwork/") }.count
        let contents = try #require(cover.contents as AnyObject?)
        let animationKeys = Set(cover.animationKeys() ?? [])
        var announcements: [String] = []
        page.announce = { _, message in announcements.append(message) }
        let control = try akRecoveryView(all ? "fst.settings.sync.clear-all" : "fst.settings.sync-storage.clear", page.view)
        #expect(control.accessibilityPerformPress())
        let sheet = try akRecoveryAlert(window)
        let expected = all ? ClearAllSyncedDataConfirmation.message(syncEnabled: enabled)
                           : ClearSyncedDataConfirmation.message(syncEnabled: enabled)
        #expect(akRecoveryFields(try #require(sheet.contentView)).contains { $0.stringValue == expected })
        let confirm = all ? ClearAllSyncedDataConfirmation.confirmID : ClearSyncedDataConfirmation.confirmID
        try akClearButton(confirm, sheet).performClick(nil)
        try await akJourneyAwait { !announcements.isEmpty && window.attachedSheet == nil }
        let expectedAnnouncement = all
            ? (enabled ? "Synced data cleared. Re-syncing song list and album art." : "Synced data cleared. Re-syncing song list.")
            : (enabled ? "Album art cleared. Re-syncing album art." : "Album art cleared.")
        #expect(announcements == [expectedAnnouncement])
        #expect((cover.contents as AnyObject?) === contents)
        #expect(Set(cover.animationKeys() ?? []).subtracting(animationKeys).isDisjoint(with: ["fade", "cover"]))
        let root = try #require(host.diskRoot).appendingPathComponent("Sync/Artwork/v2")
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("objects/\(item.sha256).img").path))
        let cleared = await session.artwork.storageSnapshot()
        #expect(cleared.count == 0 && cleared.bytes == 0)
        if enabled {
            try await akJourneyAwait {
                let phase = session.artworkSyncEngine.settingsProgress.phase
                return phase == .syncing || phase == .complete
            }
        } else {
            try await Task.sleep(for: .seconds(3))
            let after = await host.transport.paths()
            #expect(after.filter { $0.hasPrefix("/__fixture__/art/") || $0.hasPrefix("/api/sync/artwork/") }.count == beforeArt)
            #expect(!FileManager.default.fileExists(atPath: root.path))
        }
        akClearAssertIsolation(backdrop, page: page.view)
    }

    @Test(.timeLimit(.minutes(2)), arguments: [false, true])
    func terminationFlushPersistsOnlyWhenEnabled(enabled: Bool) async throws {
        let host = try AKRecoveryHost(disk: true)
        defer { host.close() }
        let session = host.navigator.context.session
        let (item, data) = try akRecoveryArtwork("flush", variant: 25)
        await host.transport.sync(200, items: [item], objects: [item.sha256: data])
        let page = host.pane(.sync)
        let window = akJourneyWindow(page)
        defer { window.close() }
        if !enabled {
            try await akClearDisable(page, window: window, session: session)
            #expect(await session.clearSyncedArtwork())
        }
        session.reconcileArtworkPaths([item.raw])
        let url = try #require(try session.client().artworkURL(item.raw))
        _ = try await session.artwork.load(url, raw: item.raw, expectedSHA256: item.sha256)
        let root = try #require(host.diskRoot).appendingPathComponent("Sync/Artwork/v2")
        let manifest = root.appendingPathComponent("manifest.json")
        let before = try? Data(contentsOf: manifest)
        if enabled { #expect(before == nil) }
        #expect(try akClearFlush(session) == .flushed)
        if enabled {
            let stored = try Data(contentsOf: manifest)
            #expect(String(decoding: stored, as: UTF8.self).contains(item.sha256))
        } else {
            #expect((try? Data(contentsOf: manifest)) == before)
            #expect(!FileManager.default.fileExists(atPath: root.path))
        }
        let (backdrop, artWindow, _) = try await akClearMount(host, raw: item.raw)
        defer { artWindow.close() }
        akClearAssertIsolation(backdrop, page: page.view)
    }

    @Test(.timeLimit(.minutes(2)))
    func disabledTerminationFlushDoesNotModifyExistingManifest() async throws {
        let host = try AKRecoveryHost(disk: true)
        defer { host.close() }
        let session = host.navigator.context.session
        let (item, data) = try akRecoveryArtwork("flush-existing", variant: 27)
        try await akClearSeed(host, item: item, data: data)
        let (backdrop, artWindow, _) = try await akClearMount(host, raw: item.raw)
        defer { artWindow.close() }
        let page = host.pane(.sync)
        let window = akJourneyWindow(page)
        defer { window.close() }
        try await akClearDisable(page, window: window, session: session)
        let manifest = try #require(host.diskRoot).appendingPathComponent("Sync/Artwork/v2/manifest.json")
        let before = try Data(contentsOf: manifest)
        let beforeDate = try manifest.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        #expect(try akClearFlush(session) == .flushed)
        #expect(try Data(contentsOf: manifest) == before)
        #expect(try manifest.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == beforeDate)
        akClearAssertIsolation(backdrop, page: page.view)
    }

    @Test(.timeLimit(.minutes(2)), arguments: [false, true], [false, true])
    func flushAndClearNeverRestoreOldArtwork(enabled: Bool, flushFirst: Bool) async throws {
        let host = try AKRecoveryHost(disk: true)
        defer { host.close() }
        let session = host.navigator.context.session
        let policy = AKRecoverySyncPolicy()
        session.artworkSyncEngine = ArtworkSyncEngine(
            session: session, inputProvider: { policy.inputs },
            preferenceProvider: { ArtworkSettingsKey.bool(.syncEnabled, default: true, in: host.preferences) }
        )
        let (item, data) = try akRecoveryArtwork("clear-flush", variant: 26)
        try await akClearSeed(host, item: item, data: data)
        let (backdrop, artWindow, _) = try await akClearMount(host, raw: item.raw)
        defer { artWindow.close() }
        let page = host.pane(.sync)
        let window = akJourneyWindow(page)
        defer { window.close() }
        if !enabled { try await akClearDisable(page, window: window, session: session) }
        await host.transport.sync(200)
        if flushFirst { #expect(try akClearFlush(session) == .flushed) }
        #expect(await session.clearSyncedArtwork())
        if !flushFirst { #expect(try akClearFlush(session) == .flushed) }
        let root = try #require(host.diskRoot).appendingPathComponent("Sync/Artwork/v2")
        let manifest = try? Data(contentsOf: root.appendingPathComponent("manifest.json"))
        #expect(manifest.map { !String(decoding: $0, as: UTF8.self).contains(item.sha256) } ?? true)
        if let manifest {
            let decoded = try JSONDecoder().decode(ArtworkDiskStore.Manifest.self, from: manifest)
            #expect(decoded.entries.isEmpty && decoded.urlToSha256.isEmpty)
        }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("objects/\(item.sha256).img").path))
        if !enabled { #expect(!FileManager.default.fileExists(atPath: root.path)) }
        akClearAssertIsolation(backdrop, page: page.view)
    }
}
#endif
