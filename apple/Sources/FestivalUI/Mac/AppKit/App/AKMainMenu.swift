#if os(macOS)
import AppKit
import FestivalCore

// MARK: - Native menu bar

/// The standard Mac menu bar and dynamic native submenu descriptors.
@MainActor
final class AKMainMenu: NSObject, NSMenuDelegate {
    private weak var owner: AKMainWindowController?

    private init(owner: AKMainWindowController) { self.owner = owner }

    /// - Parameter owner: The shell providing validated commands.
    /// - Returns: The native menu bar; the owner retains its dynamic delegate.
    static func build(owner: AKMainWindowController) -> NSMenu {
        let delegate = AKMainMenu(owner: owner)
        owner.menuDelegate = delegate
        let bar = NSMenu()
        let app = menu("Festival Score Tracker")
        add(app, "About Festival Score Tracker", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), NSApp)
        add(app, "Settings…", #selector(AKMainWindowController.fstSettings(_:)), owner, ",")
        app.addItem(.separator())
        let services = menu("Services")
        add(app, "Services", nil, nil).submenu = services
        NSApp.servicesMenu = services
        app.addItem(.separator())
        add(app, "Hide Festival Score Tracker", #selector(NSApplication.hide(_:)), NSApp, "h")
        add(app, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), NSApp, "h", flags: [.command, .option])
        add(app, "Show All", #selector(NSApplication.unhideAllApplications(_:)), NSApp)
        app.addItem(.separator())
        add(app, "Quit Festival Score Tracker", #selector(NSApplication.terminate(_:)), NSApp, "q")
        let file = menu("File")
        add(file, "Close", #selector(NSWindow.performClose(_:)), nil, "w")
        let edit = menu("Edit")
        add(edit, "Undo", Selector(("undo:")), nil, "z")
        add(edit, "Redo", Selector(("redo:")), nil, "z", flags: [.command, .shift])
        edit.addItem(.separator())
        add(edit, "Cut", #selector(NSText.cut(_:)), nil, "x")
        add(edit, "Copy", #selector(NSText.copy(_:)), nil, "c")
        add(edit, "Paste", #selector(NSText.paste(_:)), nil, "v")
        add(edit, "Select All", #selector(NSText.selectAll(_:)), nil, "a")
        edit.addItem(.separator())
        add(edit, "Search Festival…", #selector(AKMainWindowController.fstSearch(_:)), owner, "f")
        let view = menu("View")
        add(view, "Refresh", #selector(AKMainWindowController.fstRefresh(_:)), owner, "r")
        add(view, "Enter/Exit Full Screen", #selector(AKMainWindowController.fstFullScreen(_:)), owner, "f", flags: [.control, .command])
        add(view, "Sort…", #selector(AKMainWindowController.fstSort(_:)), owner)
        add(view, "Filter…", #selector(AKMainWindowController.fstFilter(_:)), owner)
        add(view, "Rank By", nil, owner).submenu = dynamic("Rank By", delegate)
        add(view, "Instrument", nil, owner).submenu = dynamic("Instrument", delegate)
        add(view, "Band Size", nil, owner).submenu = dynamic("Band Size", delegate)
        add(view, "as List", #selector(AKMainWindowController.fstLayout(_:)), owner).tag = 0
        add(view, "as Grid", #selector(AKMainWindowController.fstLayout(_:)), owner).tag = 1
        add(view, "Scroll to Selection", #selector(AKMainWindowController.fstScrollToSelection(_:)), owner, "j")
        add(view, "Show/Hide Sidebar", #selector(AKMainWindowController.fstSidebar(_:)), owner, "s", flags: [.control, .command])
        let go = menu("Go")
        add(go, "Back", #selector(AKMainWindowController.fstGoBack(_:)), owner, "[")
        add(go, "Close Detail", #selector(AKMainWindowController.fstCloseDetail(_:)), owner)
        for (index, destination) in MacDestination.allCases.enumerated() {
            let item = add(go, destination.title, #selector(AKMainWindowController.fstSelectSection(_:)), owner,
                           index < 9 ? String(index + 1) : "")
            item.identifier = .init(destination.rawValue)
        }
        add(go, "Search…", #selector(AKMainWindowController.fstSearch(_:)), owner, "k")
        let quick = add(go, "Quick Links", nil, owner)
        quick.identifier = .init("fst.quick-links.menu")
        quick.submenu = dynamic("Quick Links", delegate)
        add(go, "Next Section", #selector(AKMainWindowController.fstNextSection(_:)), owner, String(UnicodeScalar(NSDownArrowFunctionKey)!), flags: [.option, .command])
        add(go, "Previous Section", #selector(AKMainWindowController.fstPreviousSection(_:)), owner, String(UnicodeScalar(NSUpArrowFunctionKey)!), flags: [.option, .command])
        let song = menu("Song")
        add(song, "Paths…", #selector(AKMainWindowController.fstPaths(_:)), owner)
        add(song, "Open in Item Shop", #selector(AKMainWindowController.fstOpenInShop(_:)), owner)
        let profile = menu("Profile")
        add(profile, "Select/Switch Profile…", #selector(AKMainWindowController.fstProfile(_:)), owner, "p", flags: [.shift, .command])
        add(profile, "Deselect Profile", #selector(AKMainWindowController.fstDeselect(_:)), owner)
        add(profile, "Find Rival…", #selector(AKMainWindowController.fstFindRival(_:)), owner)
        add(profile, "Select This Profile", #selector(AKMainWindowController.fstSelectThisProfile(_:)), owner)
        add(profile, "View Rival's Profile", #selector(AKMainWindowController.fstViewRivalProfile(_:)), owner)
        add(profile, "Notifications", #selector(AKMainWindowController.fstNotifications(_:)), owner)
        let window = menu("Window")
        add(window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), nil, "m")
        add(window, "Zoom", #selector(NSWindow.performZoom(_:)), nil)
        add(window, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), NSApp)
        let help = menu("Help")
        add(help, "Festival Score Tracker Website", #selector(AKMainWindowController.fstWebsite(_:)), owner)
        add(help, "What's New", #selector(AKMainWindowController.fstWhatsNew(_:)), owner)
        add(help, "Licenses", #selector(AKMainWindowController.fstLicenses(_:)), owner)
        for value in [app, file, edit, view, go, song, profile, window, help] {
            value.delegate = delegate
            value.autoenablesItems = true
            let item = NSMenuItem(title: value.title, action: nil, keyEquivalent: "")
            item.submenu = value
            bar.addItem(item)
        }
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
        delegate.menuNeedsUpdate(go)
        return bar
    }

    private static func menu(_ title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        return menu
    }

    private static func dynamic(_ title: String, _ delegate: AKMainMenu) -> NSMenu {
        let menu = menu(title)
        menu.delegate = delegate
        return menu
    }

    @discardableResult
    private static func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ target: AnyObject?,
                            _ key: String = "", flags: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        item.keyEquivalentModifierMask = flags
        menu.addItem(item)
        return item
    }

    /// Build the same checked section list for Go and a page toolbar's native popup.
    static func populateQuickLinks(_ menu: NSMenu, links: QuickLinksController?, target: AnyObject, action: Selector) {
        menu.removeAllItems()
        guard let links, links.isAvailable else {
            add(menu, "No Sections", nil, target).isEnabled = false
            return
        }
        for section in links.sections {
            let item = AKQuickLinkMenuItem(title: section.accessibilityTitle, action: action, keyEquivalent: "")
            item.target = target
            menu.addItem(item)
            item.identifier = .init(section.id)
            item.indentationLevel = section.depth
            item.state = links.activeID == section.id ? .on : .off
            item.setAccessibilityRole(.menuItem)
            item.setAccessibilityLabel(section.accessibilityTitle)
            item.setAccessibilityElement(true)
            let accessibilityID = RivalCategorization.keys.contains(section.id) ? "rival-category:\(section.id)" : section.id
            item.setAccessibilityIdentifier("fst.quick-links.item.\(accessibilityID)")
            item.setAccessibilitySelected(links.activeID == section.id)
            item.image = image(for: section)
            // A nil description asks AppKit to infer a spoken name for SF Symbols.
            item.image?.accessibilityDescription = ""
            if let owner = target as? AKMainWindowController { item.isEnabled = owner.validateMenuItem(item) }
        }
    }

    private static func image(for section: QuickLinkSection) -> NSImage? {
        if let icon = section.icon {
            switch icon {
            case let .system(name): return NSImage(systemSymbolName: name, accessibilityDescription: nil)
            case let .instrument(instrument):
                return InstrumentIcon.menuPlatformImage(for: instrument, keyboard: false,
                                                        side: QuickLinkLabel.instrumentIconBaseSide(.menu))
            }
        }
        if RivalCategorization.keys.contains(section.id) || section.id.hasPrefix("rival-category:") {
            let key = section.id.hasPrefix("rival-category:") ? String(section.id.dropFirst("rival-category:".count)) : section.id
            return NSImage(systemSymbolName: RivalCategorization.quickLinkSymbol(forKey: key), accessibilityDescription: nil)
        }
        if let instrument = Instrument(rawValue: section.id) {
            return InstrumentIcon.menuPlatformImage(for: instrument, keyboard: false, side: QuickLinkLabel.instrumentIconBaseSide(.menu))
        }
        switch section.id {
        case "leaderboards": return NSImage(systemSymbolName: "trophy", accessibilityDescription: nil)
        case "rivals": return NSImage(systemSymbolName: "person.2.fill", accessibilityDescription: nil)
        case "common": return NSImage(systemSymbolName: "person.2.fill", accessibilityDescription: nil)
        case "combo": return NSImage(systemSymbolName: "person.3.fill", accessibilityDescription: nil)
        case "ahead": return NSImage(systemSymbolName: "arrow.up", accessibilityDescription: nil)
        case "behind": return NSImage(systemSymbolName: "arrow.down", accessibilityDescription: nil)
        default: return nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let owner else { return }
        if ["Rank By", "Instrument", "Band Size"].contains(menu.title) { menu.removeAllItems() }
        let state = owner.publishedMenus
        switch menu.title {
        case "Rank By", "Instrument", "Band Size":
            let (items, selector): (PageToolChoiceItems, Selector) = switch menu.title {
            case "Rank By": (.rankBy(state), #selector(AKMainWindowController.fstRankBy(_:)))
            case "Instrument": (.instrument(state), #selector(AKMainWindowController.fstInstrument(_:)))
            default: (.bandSize(state), #selector(AKMainWindowController.fstBandSize(_:)))
            }
            for option in items.choices {
                let item = Self.add(menu, option.label, selector, owner)
                item.identifier = .init(option.id)
                item.state = items.selected == option.id ? .on : .off
                item.isEnabled = items.select != nil && owner.validateMenuItem(item)
            }
        case "Quick Links":
            Self.populateQuickLinks(menu, links: owner.publishedQuickLinks, target: owner,
                                    action: #selector(AKMainWindowController.fstQuickLink(_:)))
        default:
            for item in menu.items {
                if item.identifier?.rawValue == "fst.quick-links.menu" {
                    item.setAccessibilityLabel("Quick Links")
                    item.setAccessibilityHelp("Jumps to a section of this page")
                    item.setAccessibilityValue(owner.publishedQuickLinks?.activeSection?.accessibilityTitle)
                }
                guard let action = item.action, item.target === owner else { continue }
                item.isEnabled = owner.validateMenuItem(item)
                if action == #selector(AKMainWindowController.fstLayout(_:)) {
                    item.state = state.page?.layout.map { ($0.isGrid ? 1 : 0) == item.tag } == true ? .on : .off
                }
                if action == #selector(AKMainWindowController.fstFullScreen(_:)) {
                    item.title = owner.window?.styleMask.contains(.fullScreen) == true ? "Exit Full Screen" : "Enter Full Screen"
                }
                if action == #selector(AKMainWindowController.fstSidebar(_:)) {
                    item.title = owner.sidebarCollapsed ? "Show Sidebar" : "Hide Sidebar"
                }
                if action == #selector(AKMainWindowController.fstSelectSection(_:)) {
                    let index = owner.visibleDestinations.firstIndex { $0.rawValue == item.identifier?.rawValue }
                    item.keyEquivalent = index.flatMap { $0 < 9 ? String($0 + 1) : "" } ?? ""
                    item.keyEquivalentModifierMask = .command
                }
                if action == #selector(AKMainWindowController.fstSelectThisProfile(_:)) {
                    item.title = ProfilePageMenuCommands.identityMenuTitle(for: state.profile?.identity)
                }
            }
        }
    }
}

/// A native row whose AX selection follows its checkmark, including before the menu is opened.
@MainActor
private final class AKQuickLinkMenuItem: NSMenuItem {
    override func isAccessibilityElement() -> Bool { true }

    override func isAccessibilitySelected() -> Bool { state == .on }
}
#endif
