#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Testing
@testable import FestivalUI

// MARK: - Offscreen Settings pane journey

@MainActor
private final class AKSettingsOffscreenWindow: NSWindow {
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func orderFront(_ sender: Any?) {}
    override func orderFrontRegardless() {}
}

@MainActor
@Suite(.serialized)
struct AKSettingsPaneReturnParityTests {
    /// Opens General by its toolbar action and records the four initially off accessibility controls.
    @Test func generalToolbarActionShowsAccessibilityControlsOff() async throws {
        let session = try await akJourneySession(player: true)
        let preferences = try #require(AKHostedPreferences(id: UUID()))
        for key in ["fst.accessibility.reduceMotion", "fst.accessibility.disableAnimatedArtwork",
                    "fst.accessibility.moreContrast", "fst.accessibility.lessTransparency"] {
            preferences.set(false, forKey: key)
        }
        let model = MacAppModel(session: session, storage: nil, preferences: preferences)
        let owner = try makeOwner(model: model, preferences: preferences)
        let window = try #require(owner.window)
        defer { window.close() }
        let appWasActive = NSApp.isActive
        owner.show(.sync)
        _ = try page(owner, .sync)
        try select(.general, owner: owner)
        let general = try page(owner, .general)
        #expect(window.title == "General")
        #expect(window.toolbar?.selectedItemIdentifier?.rawValue == SettingsPane.general.accessibilityIdentifier)
        let expected = [
            ("fst.settings.reduce-motion", "Reduce Motion"),
            ("fst.settings.disable-artwork-animation", "Disable Animated Artwork"),
            ("fst.settings.more-contrast", "Increase Contrast"),
            ("fst.settings.less-transparency", "Reduce Transparency"),
        ]
        let nodes = akJourneyReachableAX(general.view)
        let controls = nodes.filter { node in expected.contains { $0.0 == node.id } }
        #expect(controls.map(\.id) == expected.map(\.0))
        for (id, name) in expected {
            let node = try #require(controls.first { $0.id == id })
            #expect(node.name == name && node.role == "AXCheckBox" && node.value == "0" && node.enabled)
        }
        _ = try akJourneyBitmap(window, name: "settings-accessibility-action", reachableOnly: true, content: general.view)
        #expect(!window.isVisible && NSApp.isActive == appWasActive)
    }

    /// Exercises native toolbar actions and isolated preference restoration without ordering a window.
    @Test func toolbarSwitchingRetainsMotionAndRestoresLastPane() async throws {
        let session = try await akJourneySession()
        let preferences = try #require(AKHostedPreferences(id: UUID()))
        preferences.set(false, forKey: "fst.accessibility.reduceMotion")
        let model = MacAppModel(session: session, storage: nil, preferences: preferences)
        let owner = try makeOwner(model: model, preferences: preferences)
        let window = try #require(owner.window)
        defer { window.close() }
        let appWasActive = NSApp.isActive

        owner.show(.general)
        let general = try page(owner, .general)
        let motion = try #require(AKSettingsControls.find("fst.settings.reduce-motion", in: general.view))
        #expect(motion.accessibilityRole() == .checkBox)
        #expect(motion.accessibilityLabel() == "Reduce Motion")
        #expect((motion.accessibilityValue() as? NSNumber)?.boolValue == false)
        #expect(akJourneyReachableAX(general.view).filter { $0.id == "fst.settings.reduce-motion" }.count == 1)
        try #require(motion.accessibilityPerformPress())
        #expect(preferences.bool(forKey: "fst.accessibility.reduceMotion"))
        #expect((motion.accessibilityValue() as? NSNumber)?.boolValue == true)

        for pane in [SettingsPane.sync, .songs, .general] {
            try select(pane, owner: owner)
            let current = try page(owner, pane)
            #expect(window.title == pane.title)
            #expect(window.toolbar?.selectedItemIdentifier?.rawValue == pane.accessibilityIdentifier)
            #expect(preferences.string(forKey: SettingsPane.storageKey) == pane.rawValue)
            #expect(!akJourneyReachableAX(current.view).isEmpty)
        }
        #expect(try page(owner, .general) === general)
        #expect((motion.accessibilityValue() as? NSNumber)?.boolValue == true)

        try select(.songs, owner: owner)
        window.close()
        let reopened = try makeOwner(model: model, preferences: preferences)
        let reopenedWindow = try #require(reopened.window)
        defer { reopenedWindow.close() }
        #expect(reopened.selected == .songs)
        reopened.show(reopened.selected)
        _ = try page(reopened, .songs)
        #expect(reopenedWindow.title == "Songs")
        try select(.general, owner: reopened)
        let restored = try page(reopened, .general)
        let restoredMotion = try #require(AKSettingsControls.find("fst.settings.reduce-motion", in: restored.view))
        #expect((restoredMotion.accessibilityValue() as? NSNumber)?.boolValue == true)
        #expect(!window.isVisible && !reopenedWindow.isVisible)
        #expect(NSApp.isActive == appWasActive)
    }

    private func makeOwner(model: MacAppModel, preferences: UserDefaults) throws -> AKSettingsWindowController {
        let owner = AKSettingsWindowController(model: model, navigator: nil, preferences: preferences)
        let original = try #require(owner.window)
        let content = try #require(original.contentViewController)
        let toolbar = try #require(original.toolbar)
        original.contentViewController = nil
        original.toolbar = nil
        let window = AKSettingsOffscreenWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: 860, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = content
        window.toolbar = toolbar
        owner.window = window
        window.delegate = owner
        return owner
    }

    private func select(_ pane: SettingsPane, owner: AKSettingsWindowController) throws {
        let toolbar = try #require(owner.window?.toolbar)
        let item = try #require(owner.toolbar(toolbar, itemForItemIdentifier: .init(pane.accessibilityIdentifier),
                                             willBeInsertedIntoToolbar: false))
        #expect(item.label == pane.title)
        try #require(NSApp.sendAction(try #require(item.action), to: item.target, from: item))
    }

    private func page(_ owner: AKSettingsWindowController, _ pane: SettingsPane) throws -> AKSettingsViewController {
        let page = try #require(owner.window?.contentViewController?.children.first as? AKSettingsViewController)
        #expect(page.pane == pane)
        page.view.layoutSubtreeIfNeeded()
        return page
    }
}
#endif
