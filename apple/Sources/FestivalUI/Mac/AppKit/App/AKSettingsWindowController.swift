#if os(macOS)
import AppKit
import FestivalAppSupport

// MARK: - Settings window

/// The separate native Settings window, restoring its last pane without changing sidebar selection.
@MainActor
final class AKSettingsWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    private let model: MacAppModel
    private weak var navigator: (any AKNavigating)?
    private let preferences: UserDefaults
    private(set) var selected: SettingsPane = .general
    private var topic: SettingsTopic?
    private let content = NSViewController()
    private var controllers: [SettingsPane: NSViewController] = [:]

    /// - Parameters:
    ///   - model: The one retained process model.
    ///   - navigator: The primary shell for Settings actions.
    ///   - preferences: The window's pane restoration domain.
    init(model: MacAppModel, navigator: (any AKNavigating)?, preferences: UserDefaults = .standard) {
        self.model = model
        self.navigator = navigator
        self.preferences = preferences
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: NSSize(width: 860, height: 620)),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.minSize = NSSize(width: 560, height: 420)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        if preferences === UserDefaults.standard { window.setFrameAutosaveName("FestivalSettingsWindow") }
        window.toolbarStyle = .preference
        super.init(window: window)
        window.delegate = self
        content.view = NSView(frame: NSRect(origin: .zero, size: NSSize(width: 860, height: 620)))
        window.contentViewController = content
        let toolbar = NSToolbar(identifier: "FestivalSettingsToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        selected = SettingsPane.restored(from: preferences.string(forKey: SettingsPane.storageKey))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// - Parameters:
    ///   - pane: The pane to show.
    ///   - topic: An explicit topic to focus within that pane.
    func show(_ pane: SettingsPane, topic: SettingsTopic? = nil) {
        selected = pane
        self.topic = topic
        preferences.set(pane.rawValue, forKey: SettingsPane.storageKey)
        if let old = content.children.first { old.view.removeFromSuperview(); old.removeFromParent() }
        let controller: NSViewController
        if let topic {
            controller = AKSettingsRoutes.make(.settingsTopic(topic), context: context, preferences: preferences)
                ?? AKSettingsRoutes.settings(pane, context: context, preferences: preferences)
        } else {
            controller = controllers[pane] ?? AKSettingsRoutes.settings(pane, context: context, preferences: preferences)
            controllers[pane] = controller
        }
        content.addChild(controller)
        AKLayout.pin(controller.view, in: content.view)
        window?.title = pane.title
        window?.toolbar?.selectedItemIdentifier = .init("fst.settings.pane.\(pane.rawValue)")
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Opens Licenses inside About, without navigating the main window.
    func showLicenses() {
        show(.about)
        if let old = content.children.first { old.view.removeFromSuperview(); old.removeFromParent() }
        guard let controller = AKSettingsRoutes.make(.licenses, context: context) else { return }
        content.addChild(controller)
        AKLayout.pin(controller.view, in: content.view)
        window?.title = "Licenses"
    }

    private var context: AKContext {
        AKContext(model: model, navigator: navigator, section: .settings, surface: .settingsWindow)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsPane.allCases.map { .init("fst.settings.pane.\($0.rawValue)") }
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }
    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let pane = SettingsPane.allCases.first(where: { identifier.rawValue == "fst.settings.pane.\($0.rawValue)" }) else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = pane.title
        item.paletteLabel = pane.title
        item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
        item.target = self
        item.action = #selector(selectPane(_:))
        return item
    }
    @objc private func selectPane(_ sender: NSToolbarItem) {
        if let pane = SettingsPane.allCases.first(where: { sender.itemIdentifier.rawValue == "fst.settings.pane.\($0.rawValue)" }) {
            show(pane)
        }
    }
}
#endif
