#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Real-shell profile actions

@MainActor
@Suite(.serialized)
struct AKProfileSelectionActionParityTests {
    private func view(_ root: NSView, _ id: String) -> NSView? {
        root.layoutSubtreeIfNeeded()
        return ([root] + root.subviews.flatMap { descendants($0) }).first { $0.accessibilityIdentifier() == id }
    }

    private func descendants(_ root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap { descendants($0) }
    }

    private func button(_ window: NSWindow, _ title: String) throws -> NSButton {
        try #require(window.contentView.map { descendants($0) }?.compactMap { $0 as? NSButton }
            .first { $0.title == title })
    }

    private func picker(_ owner: AKMainWindowController, _ window: NSWindow, sidebar: Bool) async throws
        -> AKSearchSheetController {
        if sidebar {
            let root = try #require(window.contentView)
            let select = try #require(view(root, "fst.profile.sidebar.select") as? NSButton)
            try akJourneyPress(select)
        } else {
            owner.fstProfile(nil)
        }
        try await akJourneyAwait { window.attachedSheet?.contentViewController is AKSearchSheetController }
        return try #require(window.attachedSheet?.contentViewController as? AKSearchSheetController)
    }

    private func openPlayer(_ id: String, from picker: AKSearchSheetController) async throws {
        let field = try #require(view(picker.view, "fst.profile.search") as? NSSearchField)
        let nodes = akJourneyReachableAX(picker.view)
        #expect(nodes.contains { $0.id == "fst.profile.search" && $0.name == "Search players and bands" })
        #expect(nodes.contains { $0.id == "fst.profile.close" && $0.name == "Close" })
        field.stringValue = "Fixture"
        picker.controlTextDidChange(Notification(name: NSText.didChangeNotification, object: field))
        try await akJourneyAwait {
            akJourneyReachableAX(picker.view).contains { $0.id == "fst.profile.result.\(id)" && $0.enabled }
        }
        let row = try #require(view(picker.view, "fst.profile.result.\(id)"))
        #expect(row.accessibilityPerformPress())
    }

    private func identity(_ window: NSWindow) async throws {
        try await akJourneyAwait {
            window.toolbar?.items.contains { $0.itemIdentifier.rawValue == "fst.player.identity" && $0.isEnabled } == true
        }
        let item = try #require(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "fst.player.identity" })
        let action = try #require(item.action)
        try #require(NSApp.sendAction(action, to: item.target, from: item))
    }

    @Test func pickerEscapePreservesAnonymousSelection() async throws {
        let origin = try await RivalsMockService.shared.baseURL()
        try #require(origin.scheme == "http" && origin.host == "127.0.0.1" && (origin.port ?? 0) > 0)
        let client = try FestivalAPI(baseURL: origin, transport: URLSessionHTTPTransport())
        let suite = "fst.tests.ak-profile-escape.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = FestivalSession(factory: { client }, selectionStorage: defaults, artworkSettingsStorage: defaults)
        let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: defaults), environment: [:])
        let owner = AKMainWindowController(model: MacAppModel(session: session, storage: nil), launcher: launcher)
        let window = try #require(owner.window)
        window.setFrameAutosaveName("")
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderOut(nil)
        defer { owner.close() }

        let picker = try await picker(owner, window, sidebar: true)
        let sheet = try #require(window.attachedSheet)
        let field = try #require(view(picker.view, "fst.profile.search") as? NSSearchField)
        #expect(sheet.firstResponder === field || sheet.firstResponder === field.currentEditor())
        let nodes = akJourneyReachableAX(picker.view)
        let fieldIndex = try #require(nodes.firstIndex { $0.id == "fst.profile.search" })
        let scopeIndex = try #require(nodes.firstIndex { $0.id == "fst.profile.scope" })
        let closeIndex = try #require(nodes.firstIndex { $0.id == "fst.profile.close" })
        #expect(fieldIndex < scopeIndex && scopeIndex < closeIndex)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil,
                characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
            sheet.sendEvent(event)
        }
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(session.selectedPlayer == nil)
        #expect(defaults.data(forKey: SelectedPlayerIdentity.storageKey) == nil)
    }

    @Test func anonymousPickerViewsPlayerTwoWithoutSelecting() async throws {
        _ = NSApplication.shared
        let origin = try await RivalsMockService.shared.baseURL()
        try #require(origin.scheme == "http" && origin.host == "127.0.0.1" && (origin.port ?? 0) > 0)
        let client = try FestivalAPI(baseURL: origin, transport: URLSessionHTTPTransport())
        let suite = "fst.tests.ak-profile-view.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = FestivalSession(factory: { client }, selectionStorage: defaults, artworkSettingsStorage: defaults)
        let model = MacAppModel(session: session, storage: nil)
        let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: defaults), environment: [:])
        let owner = AKMainWindowController(model: model, launcher: launcher)
        let window = try #require(owner.window)
        window.setFrameAutosaveName("")
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderOut(nil)
        defer { owner.close() }

        #expect(session.selectedPlayer == nil)
        let picker = try await picker(owner, window, sidebar: true)
        try await openPlayer("fixture-player-2", from: picker)
        let route = AppRoute.player(accountId: "fixture-player-2", displayName: "Fixture Player 2")
        let root = try #require(window.contentView)
        try await akJourneyAwait {
            window.attachedSheet == nil && model.navigation.currentPath.last == route
                && akJourneyReachableAX(root).contains { $0.id == "fst.player.available" }
                && akJourneyReachableAX(root).contains { $0.name.contains("Fixture Player 2") }
        }
        #expect(session.selectedPlayer == nil)
        #expect(defaults.data(forKey: SelectedPlayerIdentity.storageKey) == nil)
        let action = try #require(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "fst.player.identity" })
        #expect(action.label == "Select Profile" && action.isEnabled)
    }

    @Test func realPickerSelectsSwitchesAndConfirmsDeselect() async throws {
        _ = NSApplication.shared
        let origin = try await RivalsMockService.shared.baseURL()
        try #require(origin.scheme == "http" && origin.host == "127.0.0.1" && (origin.port ?? 0) > 0)
        let client = try FestivalAPI(baseURL: origin, transport: URLSessionHTTPTransport())
        let suite = "fst.tests.ak-profile-actions.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = FestivalSession(factory: { client }, selectionStorage: defaults, artworkSettingsStorage: defaults)
        let model = MacAppModel(session: session, storage: nil)
        let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: defaults), environment: [:])
        let owner = AKMainWindowController(model: model, launcher: launcher)
        let window = try #require(owner.window)
        window.setFrameAutosaveName("")
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderOut(nil)
        defer { owner.close() }

        #expect(session.selectedPlayer == nil)
        let first = try await picker(owner, window, sidebar: true)
        try await openPlayer("fixture-player-1", from: first)
        try await akJourneyAwait { window.attachedSheet == nil && !model.navigation.currentPath.isEmpty }
        #expect(session.selectedPlayer == nil)
        try await identity(window)
        try await akJourneyAwait { session.selectedPlayer?.accountId == "fixture-player-1" }
        let storedFirst = try #require(defaults.data(forKey: SelectedPlayerIdentity.storageKey))
        #expect(try JSONDecoder().decode(SelectedPlayerIdentity.self, from: storedFirst).accountId == "fixture-player-1")

        let second = try await picker(owner, window, sidebar: false)
        try await openPlayer("fixture-player-2", from: second)
        try await akJourneyAwait { window.attachedSheet == nil && model.navigation.currentPath.last == .player(accountId: "fixture-player-2", displayName: "Fixture Player 2") }
        #expect(session.selectedPlayer?.accountId == "fixture-player-1")
        let route = model.navigation.currentPath
        try await identity(window)
        let cancelAlert = try #require(window.attachedSheet)
        try button(cancelAlert, "Cancel").performClick(nil)
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(session.selectedPlayer?.accountId == "fixture-player-1")
        #expect(model.navigation.currentPath == route)
        #expect(defaults.data(forKey: SelectedPlayerIdentity.storageKey) == storedFirst)

        try await identity(window)
        let switchAlert = try #require(window.attachedSheet)
        try button(switchAlert, "Switch Profile").performClick(nil)
        try await akJourneyAwait { window.attachedSheet == nil && session.selectedPlayer?.accountId == "fixture-player-2" }
        let storedSecond = try #require(defaults.data(forKey: SelectedPlayerIdentity.storageKey))
        #expect(try JSONDecoder().decode(SelectedPlayerIdentity.self, from: storedSecond).accountId == "fixture-player-2")

        let root = try #require(window.contentView)
        try await akJourneyAwait { view(root, "fst.profile.sidebar.deselect") != nil }
        let deselect = try #require(view(root, "fst.profile.sidebar.deselect") as? NSButton)
        try akJourneyPress(deselect)
        let deselectAlert = try #require(window.attachedSheet)
        try button(deselectAlert, "Cancel").performClick(nil)
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(session.selectedPlayer?.accountId == "fixture-player-2")
        #expect(defaults.data(forKey: SelectedPlayerIdentity.storageKey) == storedSecond)
        try akJourneyPress(deselect)
        let confirm = try #require(window.attachedSheet)
        try button(confirm, "Deselect Profile").performClick(nil)
        try await akJourneyAwait { window.attachedSheet == nil && session.selectedPlayer == nil }
        #expect(defaults.data(forKey: SelectedPlayerIdentity.storageKey) == nil)
        #expect(model.navigation.selected == .songs)
    }
}
#endif
