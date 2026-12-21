#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Hosted shell fixtures

@MainActor
private final class AKRecoveryList: NSTableView, AKListNavigable {
    var selectionCount: Int { 3 }
    var selectedIndex: Int?
    var activated: [Int] = []
    var scrolled: [Int] = []

    func activateSelection() { if let selectedIndex { activated.append(selectedIndex) } }
    func scrollSelectionToVisible() { if let selectedIndex { scrolled.append(selectedIndex) } }
    func nextSection(_ forward: Bool) {}
    func copySelection() {}
}

@MainActor
private final class AKRecoveryPage: AKPageController {
    let list = AKRecoveryList()
    let links = QuickLinksController()
    var actions: [String] = []
    var rank = "totalscore"
    var instrument = Instrument.lead.rawValue
    var band = BandType.duets
    var grid = false
    var identity: ProfileIdentityAction = .select

    override var primaryList: (any AKListNavigable)? { list }
    override var initialResponder: NSView? { nil }
    override var quickLinks: QuickLinksController? { links }
    override var copyText: String? { list.selectedIndex.map { "Recovery row \($0)" } }
    override var pageMenus: PageToolMenuState {
        var state = PageToolMenuState()
        state.page = PageMenuCommands(
            sort: { [weak self] in self?.actions.append("sort") },
            filter: { [weak self] in self?.actions.append("filter") },
            findRival: { [weak self] in self?.actions.append("find") },
            layout: PageMenuLayoutChoice(isGrid: grid, select: { [weak self] in
                self?.grid = $0
                self?.actions.append($0 ? "grid" : "list")
            })
        )
        state.rankBy = RankByMenuCommands(options: [
            .init(id: "totalscore", label: "Total Score"), .init(id: "fullcombos", label: "Full Combos"),
        ], selected: rank, select: { [weak self] in
            self?.rank = $0
            self?.actions.append("rank:\($0)")
        })
        state.instrument = InstrumentMenuCommands(options: InstrumentMenuCommands.options(for: [.lead, .bass]),
                                                   selected: instrument, select: { [weak self] in
            self?.instrument = $0
            self?.actions.append("instrument:\($0)")
        })
        state.bandSize = BandSizeMenuCommands(selected: band, select: { [weak self] in
            self?.band = $0
            self?.actions.append("band:\($0.rawValue)")
        })
        state.profile = ProfilePageMenuCommands(identity: identity, performIdentity: { [weak self] in
            self?.actions.append("identity")
        }, viewRivalProfile: { [weak self] in self?.actions.append("rival") })
        state.song = SongMenuCommands(songId: "fixture", paths: { [weak self] in self?.actions.append("paths") },
                                      openShop: { [weak self] in self?.actions.append("shop") })
        return state
    }

    override var toolbarActions: [AKToolbarAction] {
        super.toolbarActions + [.init(.init("fst.recovery.sort"), title: "Recovery Sort", symbol: "arrow.up.arrow.down",
                                      action: #selector(sort), accessibilityValue: grid ? "Grid" : "List")]
    }

    override func loadView() {
        view = NSView()
        list.frame = NSRect(x: 0, y: 0, width: 320, height: 220)
        list.refusesFirstResponder = false
        list.setAccessibilityIdentifier("fst.recovery.list")
        view.addSubview(list)
    }

    override func refresh() async { actions.append("refresh") }

    @objc func sort(_ sender: Any?) { actions.append("toolbar-sort") }

    /// Publishes a stable fixture jump list so menu and shell operate on real native state.
    func configureLinks() {
        links.configure(title: "Recovery Sections", explicit: [
            .init(id: "recovery.first", title: "First"),
            .init(id: "recovery.second", title: "Second"),
            .init(id: "recovery.third", title: "Third"),
        ])
    }
}

@MainActor
private func akRecoveryLauncher() throws -> (String, UserDefaults, WhatsNewLauncher) {
    let suite = "fst.tests.ak-recovery.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    return (suite, defaults, WhatsNewLauncher(store: ChangelogSeenStore(defaults: defaults), environment: [:]))
}

@MainActor
private func akRecoveryOwner(_ model: MacAppModel, _ launcher: WhatsNewLauncher,
                             page: AKRecoveryPage? = nil) throws -> (AKMainWindowController, NSWindow) {
    let owner = AKMainWindowController(model: model, launcher: launcher) { section, context in
        if section == .songs, let page { return page }
        return AKRouteDestination.root(for: section, context: context)
    }
    let window = try #require(owner.window)
    window.setFrameAutosaveName("")
    window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
    window.isReleasedWhenClosed = false
    window.orderOut(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    return (owner, window)
}

@MainActor
private func akRecoveryMenus(_ owner: AKMainWindowController) -> (NSMenu, () -> Void) {
    let app = NSApplication.shared
    let saved = (app.windowsMenu, app.servicesMenu, app.helpMenu)
    return (AKMainMenu.build(owner: owner), {
        app.windowsMenu = saved.0
        app.servicesMenu = saved.1
        app.helpMenu = saved.2
    })
}

@MainActor
private func akRecoveryMenu(_ bar: NSMenu, _ title: String) throws -> NSMenu {
    try #require(bar.item(withTitle: title)?.submenu)
}

@MainActor
private func akRecoveryItem(_ menu: NSMenu, _ title: String) throws -> NSMenuItem {
    try #require(menu.item(withTitle: title))
}

@MainActor
private func akRecoveryView(_ root: NSView, _ id: String) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akRecoveryView($0, id) }.first
}

@MainActor
private func akRecoverySheet(_ title: String) -> NSViewController {
    let controller = NSViewController()
    controller.title = title
    controller.preferredContentSize = NSSize(width: 420, height: 240)
    controller.view = NSView(frame: NSRect(origin: .zero, size: controller.preferredContentSize))
    let label = NSTextField(labelWithString: title)
    label.setAccessibilityIdentifier("fst.recovery.sheet.\(title)")
    label.setAccessibilityLabel(title)
    controller.view.addSubview(label)
    return controller
}

@MainActor
private func akRecoveryKey(_ window: NSWindow, _ keyCode: UInt16, _ characters: String) throws {
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        let event = try #require(NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: [.function, .numericPad],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
        ))
        window.sendEvent(event)
    }
}

// MARK: - Recovery journeys

@Suite(.serialized)
@MainActor
struct AKWindowRecoveryTests {
    @Test func occlusionSuspendsOnlyTheAffectedWindowAndPreservesItsSelection() async throws {
        let (suite, defaults, launcher) = try akRecoveryLauncher()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = MacAppModel(session: try await akJourneySession(), storage: nil, initial: .leaderboards)
        let (owner, window) = try akRecoveryOwner(model, launcher)
        defer { withExtendedLifetime(owner) { window.close() } }
        owner.push(.fullRankings(instrument: .lead, rankBy: "totalscore"))
        let path = model.navigation.paths[.leaderboards]
        try #require(!window.occlusionState.contains(.visible))
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        try await akJourneyAwait { !model.isWindowVisible }
        #expect(model.navigation.paths[.leaderboards] == path)
        #expect(model.navigation.selected == .leaderboards)
        #expect(akJourneyAX(try #require(window.contentView)).contains { $0.id == "fst.nav.leaderboards" && $0.selected })
    }

    @Test func nativeMenuActionsAndValidationFollowTheFocusedPage() async throws {
        let (suite, defaults, launcher) = try akRecoveryLauncher()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = MacAppModel(session: try await akJourneySession(), storage: nil, initial: .songs)
        let page = AKRecoveryPage(context: AKContext(model: model, navigator: nil))
        page.configureLinks()
        let (owner, window) = try akRecoveryOwner(model, launcher, page: page)
        defer { withExtendedLifetime(owner) { window.close() } }
        let (bar, restoreMenus) = akRecoveryMenus(owner)
        defer { restoreMenus() }
        let go = try akRecoveryMenu(bar, "Go")
        let view = try akRecoveryMenu(bar, "View")
        let profile = try akRecoveryMenu(bar, "Profile")
        let song = try akRecoveryMenu(bar, "Song")
        owner.menuDelegate?.menuNeedsUpdate(view)
        owner.menuDelegate?.menuNeedsUpdate(go)
        owner.menuDelegate?.menuNeedsUpdate(profile)
        owner.menuDelegate?.menuNeedsUpdate(song)
        #expect(try akRecoveryItem(go, "Back").isEnabled == false)
        #expect(try akRecoveryItem(go, "Close Detail").isEnabled == false)
        #expect(try akRecoveryItem(go, "Previous Section").isEnabled == false)
        #expect(try akRecoveryItem(go, "Next Section").isEnabled)
        #expect(try akRecoveryItem(view, "Scroll to Selection").isEnabled == false)
        #expect(try akRecoveryItem(profile, "Notifications").isEnabled == false)
        #expect(try akRecoveryItem(profile, "Deselect Profile").isEnabled == false)
        #expect(try akRecoveryItem(profile, "Select This Profile").isEnabled)
        #expect(try akRecoveryItem(profile, "View Rival's Profile").isEnabled)
        #expect(try akRecoveryItem(song, "Paths…").isEnabled)
        #expect(try akRecoveryItem(song, "Open in Item Shop").isEnabled)
        #expect(try akRecoveryItem(view, "Hide Sidebar").keyEquivalent == "s")
        #expect(try akRecoveryItem(view, "Enter Full Screen").keyEquivalent == "f")
        #expect(try akRecoveryItem(view, "Enter Full Screen").keyEquivalentModifierMask == [.control, .command])
        let commands = MacDebugHooks.describe(bar).map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(commands.contains { $0.hasPrefix("Close ⌘W") })
        #expect(commands.contains { $0.hasPrefix("Settings… ⌘,") })
        #expect(commands.contains { $0.hasPrefix("Enter Full Screen ⌃⌘F") })
        #expect(commands.contains { $0.hasPrefix("Search Festival… ⌘F") })
        #expect(commands.contains { $0.hasPrefix("Redo ⇧⌘Z") })
        #expect(commands.contains { $0.hasPrefix("Back ⌘[") && $0.hasSuffix("(disabled)") })
        let quick = try akRecoveryItem(go, "Quick Links")
        #expect(quick.accessibilityLabel() == "Quick Links")
        #expect(quick.accessibilityHelp() == "Jumps to a section of this page")
        #expect(quick.accessibilityValue() as? String == "First")
        let toolbar = try #require(window.toolbar)
        #expect(owner.toolbarAllowedItemIdentifiers(toolbar) == owner.toolbarDefaultItemIdentifiers(toolbar))
        #expect(owner.toolbar(toolbar, itemForItemIdentifier: .toggleSidebar, willBeInsertedIntoToolbar: true) == nil)
        #expect(owner.toolbar(toolbar, itemForItemIdentifier: .init("fst.recovery.missing"), willBeInsertedIntoToolbar: true) == nil)
        let sortToolbar = try #require(toolbar.items.first { $0.itemIdentifier.rawValue == "fst.recovery.sort" })
        #expect(sortToolbar.label == "Recovery Sort" && sortToolbar.isEnabled)
        #expect(sortToolbar.action == #selector(AKRecoveryPage.sort))
        #expect(sortToolbar.target === page)
        let button = try #require(sortToolbar.view as? NSButton)
        try akJourneyPress(button)
        #expect(page.actions == ["toolbar-sort"])
        view.performActionForItem(at: view.index(of: try akRecoveryItem(view, "Sort…")))
        view.performActionForItem(at: view.index(of: try akRecoveryItem(view, "Filter…")))
        profile.performActionForItem(at: profile.index(of: try akRecoveryItem(profile, "Find Rival…")))
        profile.performActionForItem(at: profile.index(of: try akRecoveryItem(profile, "Select This Profile")))
        profile.performActionForItem(at: profile.index(of: try akRecoveryItem(profile, "View Rival's Profile")))
        song.performActionForItem(at: song.index(of: try akRecoveryItem(song, "Paths…")))
        song.performActionForItem(at: song.index(of: try akRecoveryItem(song, "Open in Item Shop")))
        #expect(Array(page.actions.suffix(7)) == ["sort", "filter", "find", "identity", "rival", "paths", "shop"])
        page.identity = .switchTo
        owner.menuDelegate?.menuNeedsUpdate(profile)
        #expect(try akRecoveryItem(profile, "Switch to This Profile").isEnabled)
        owner.fstRefresh(nil)
        try await akJourneyAwait { page.actions.last == "refresh" }
        owner.fstScrollToSelection(nil)
        #expect(page.list.scrolled.isEmpty)
        owner.select(.leaderboards)
        owner.menuDelegate?.menuNeedsUpdate(song)
        #expect(try akRecoveryItem(song, "Paths…").isEnabled == false)
        #expect(try akRecoveryItem(song, "Open in Item Shop").isEnabled == false)
    }

    @Test func nativeDynamicMenusKeepCheckmarksAndJumpTheSameQuickLinks() async throws {
        let (suite, defaults, launcher) = try akRecoveryLauncher()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = MacAppModel(session: try await akJourneySession(), storage: nil, initial: .songs)
        let page = AKRecoveryPage(context: AKContext(model: model, navigator: nil))
        page.configureLinks()
        let (owner, window) = try akRecoveryOwner(model, launcher, page: page)
        defer { withExtendedLifetime(owner) { window.close() } }
        let (bar, restoreMenus) = akRecoveryMenus(owner)
        defer { restoreMenus() }
        let go = try akRecoveryMenu(bar, "Go")
        let view = try akRecoveryMenu(bar, "View")
        let rank = try akRecoveryMenu(view, "Rank By")
        let instrument = try akRecoveryMenu(view, "Instrument")
        let band = try akRecoveryMenu(view, "Band Size")
        owner.menuDelegate?.menuNeedsUpdate(rank)
        owner.menuDelegate?.menuNeedsUpdate(instrument)
        owner.menuDelegate?.menuNeedsUpdate(band)
        #expect(try akRecoveryItem(rank, "Total Score").state == .on)
        #expect(try akRecoveryItem(instrument, "Lead").state == .on)
        #expect(try akRecoveryItem(band, "Duos").state == .on)
        rank.performActionForItem(at: rank.index(of: try akRecoveryItem(rank, "Full Combos")))
        instrument.performActionForItem(at: instrument.index(of: try akRecoveryItem(instrument, "Bass")))
        band.performActionForItem(at: band.index(of: try akRecoveryItem(band, "Trios")))
        owner.menuDelegate?.menuNeedsUpdate(rank)
        owner.menuDelegate?.menuNeedsUpdate(instrument)
        owner.menuDelegate?.menuNeedsUpdate(band)
        #expect(try akRecoveryItem(rank, "Full Combos").state == .on)
        #expect(try akRecoveryItem(instrument, "Bass").state == .on)
        #expect(try akRecoveryItem(band, "Trios").state == .on)
        #expect(page.actions == ["rank:fullcombos", "instrument:Solo_Bass", "band:Band_Trios"])
        owner.menuDelegate?.menuNeedsUpdate(view)
        #expect(try akRecoveryItem(view, "as List").state == .on)
        view.performActionForItem(at: view.index(of: try akRecoveryItem(view, "as Grid")))
        owner.menuDelegate?.menuNeedsUpdate(view)
        #expect(try akRecoveryItem(view, "as Grid").state == .on)
        #expect(try akRecoveryItem(view, "as List").state == .off)
        let quick = try akRecoveryMenu(go, "Quick Links")
        owner.menuDelegate?.menuNeedsUpdate(quick)
        #expect(quick.items.map(\.title) == ["First", "Second", "Third"])
        #expect(quick.items.allSatisfy { $0.isAccessibilityElement() && $0.accessibilityRole() == .menuItem })
        #expect(page.links.activeID == "recovery.first")
        #expect(quick.items.map { $0.isAccessibilitySelected() } == [true, false, false])
        owner.fstNextSection(nil)
        #expect(page.links.activeID == "recovery.second")
        owner.menuDelegate?.menuNeedsUpdate(quick)
        #expect(quick.items.map { $0.isAccessibilitySelected() } == [false, true, false])
        quick.performActionForItem(at: quick.index(of: try akRecoveryItem(quick, "Third")))
        #expect(page.links.activeID == "recovery.third")
        owner.menuDelegate?.menuNeedsUpdate(go)
        owner.menuDelegate?.menuNeedsUpdate(quick)
        #expect(try akRecoveryItem(go, "Next Section").isEnabled == false)
        #expect(try akRecoveryItem(go, "Previous Section").isEnabled)
        #expect(quick.items.map { $0.isAccessibilitySelected() } == [false, false, true])
        owner.fstPreviousSection(nil)
        #expect(page.links.activeID == "recovery.second")
        owner.menuDelegate?.menuNeedsUpdate(go)
        #expect(try akRecoveryItem(go, "Quick Links").accessibilityValue() as? String == "Second")
        #expect(page.links.jumpSerial == 3)
    }

    @Test func nativeQuickLinkMenuUsesStableAXIdsAndAnUnavailableState() async throws {
        let (suite, defaults, launcher) = try akRecoveryLauncher()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = MacAppModel(session: try await akJourneySession(), storage: nil, initial: .songs)
        let (owner, window) = try akRecoveryOwner(model, launcher)
        defer { withExtendedLifetime(owner) { window.close() } }
        let links = QuickLinksController()
        let menu = NSMenu(title: "Quick Links")
        AKMainMenu.populateQuickLinks(menu, links: links, target: owner, action: #selector(AKMainWindowController.fstQuickLink(_:)))
        #expect(menu.items.map(\.title) == ["No Sections"])
        #expect(menu.items.first?.isEnabled == false)
        links.configure(title: "Quick Links", explicit: [
            .init(id: "common", title: "Common"),
            .init(id: "combo", title: "Combo"),
            .init(id: "ahead", title: "Ahead"),
            .init(id: "behind", title: "Behind"),
            .init(id: "rival-category:closest_battles", title: "Closest Battles"),
            .init(id: "Solo_Guitar", title: "Lead"),
        ])
        links.jump(to: "ahead")
        AKMainMenu.populateQuickLinks(menu, links: links, target: owner, action: #selector(AKMainWindowController.fstQuickLink(_:)))
        #expect(menu.items.map(\.title) == ["Common", "Combo", "Ahead", "Behind", "Closest Battles", "Lead"])
        #expect(menu.items.allSatisfy { $0.image != nil && $0.image?.accessibilityDescription?.isEmpty != false })
        #expect(menu.items.allSatisfy { $0.isEnabled && $0.isAccessibilityElement() })
        #expect(menu.items.map { $0.isAccessibilitySelected() } == [false, false, true, false, false, false])
        #expect(menu.items.map { $0.accessibilityIdentifier() } == [
            "fst.quick-links.item.common", "fst.quick-links.item.combo", "fst.quick-links.item.ahead",
            "fst.quick-links.item.behind", "fst.quick-links.item.rival-category:closest_battles",
            "fst.quick-links.item.Solo_Guitar",
        ])
    }

    @Test func nativeResponderSelectionAndCopyStayInTheFocusedList() async throws {
        let (suite, defaults, launcher) = try akRecoveryLauncher()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = MacAppModel(session: try await akJourneySession(), storage: nil, initial: .songs)
        let page = AKRecoveryPage(context: AKContext(model: model, navigator: nil))
        page.configureLinks()
        let (owner, window) = try akRecoveryOwner(model, launcher, page: page)
        defer { withExtendedLifetime(owner) { window.close() } }
        let (bar, restoreMenus) = akRecoveryMenus(owner)
        defer { restoreMenus() }
        let view = try akRecoveryMenu(bar, "View")
        let copy = try #require(window.nextResponder as? MacSelectionCopyResponder)
        copy.pasteboard = NSPasteboard(name: NSPasteboard.Name("fst.tests.ak-recovery.\(UUID().uuidString)"))
        let pasteboard = copy.pasteboard
        defer { pasteboard.releaseGlobally() }
        #expect(!copy.responds(to: #selector(MacSelectionCopyResponder.copy(_:))))
        #expect(window.makeFirstResponder(nil))
        #expect(window.firstResponder == nil || window.firstResponder === window)
        owner.moveUp(nil)
        #expect(page.list.selectedIndex == 2)
        #expect(copy.responds(to: #selector(MacSelectionCopyResponder.copy(_:))))
        copy.copy(nil)
        #expect(pasteboard.string(forType: .string) == "Recovery row 2")
        owner.moveDown(nil)
        #expect(page.list.selectedIndex == 2)
        owner.moveToBeginningOfDocument(nil)
        #expect(page.list.selectedIndex == 0)
        owner.moveDown(nil)
        #expect(page.list.selectedIndex == 1)
        owner.moveToEndOfDocument(nil)
        #expect(page.list.selectedIndex == 2)
        owner.fstScrollToSelection(nil)
        owner.insertNewline(nil)
        #expect(page.list.scrolled == [2, 1, 2])
        #expect(page.list.activated == [2])
        owner.menuDelegate?.menuNeedsUpdate(view)
        #expect(try akRecoveryItem(view, "Scroll to Selection").isEnabled)
        owner.cancelOperation(nil)
        #expect(page.list.selectedIndex == nil)
        #expect(!copy.responds(to: #selector(MacSelectionCopyResponder.copy(_:))))
        owner.menuDelegate?.menuNeedsUpdate(view)
        #expect(try akRecoveryItem(view, "Scroll to Selection").isEnabled == false)
        #expect(window.makeFirstResponder(page.list))
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
        page.view.addSubview(editor)
        editor.string = "text selection"
        #expect(window.makeFirstResponder(editor))
        #expect(window.firstResponder === editor)
        try akRecoveryKey(window, 125, "\u{F701}")
        #expect(page.list.selectedIndex == nil)
        #expect(window.makeFirstResponder(page.list))
        page.list.selectedIndex = 1
        owner.cancelOperation(nil)
        #expect(page.list.selectedIndex == nil)
    }

    @Test func nativeSheetQueueRetainsDistinctControllersAndDisablesCommands() async throws {
        let (suite, defaults, launcher) = try akRecoveryLauncher()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = MacAppModel(session: try await akJourneySession(), storage: nil, initial: .songs)
        let (owner, window) = try akRecoveryOwner(model, launcher)
        defer { withExtendedLifetime(owner) { window.close() } }
        owner.dismissSheet()
        #expect(window.attachedSheet == nil)
        let first = akRecoverySheet("First")
        let second = akRecoverySheet("Second")
        owner.presentSheet(first)
        let firstWindow = try #require(window.attachedSheet)
        #expect(firstWindow.contentViewController === first)
        #expect(firstWindow.title == "First")
        owner.presentSheet(first)
        owner.presentSheet(second)
        owner.presentSheet(second)
        #expect(window.attachedSheet === firstWindow)
        let toolbar = try #require(window.toolbar)
        #expect(toolbar.items.filter { $0.itemIdentifier == .akSearch }.allSatisfy { !$0.isEnabled })
        let (bar, restoreMenus) = akRecoveryMenus(owner)
        defer { restoreMenus() }
        let view = try akRecoveryMenu(bar, "View")
        owner.menuDelegate?.menuNeedsUpdate(view)
        #expect(try akRecoveryItem(view, "Refresh").isEnabled == false)
        #expect(try akRecoveryItem(view, "Hide Sidebar").isEnabled)
        #expect(try akRecoveryItem(view, "Enter Full Screen").isEnabled)
        #expect(!owner.validateMenuItem(NSMenuItem(title: "No action", action: nil, keyEquivalent: "")))
        owner.cancelOperation(nil)
        try await akJourneyAwait { window.attachedSheet !== firstWindow && window.attachedSheet?.contentViewController === second }
        let secondWindow = try #require(window.attachedSheet)
        #expect(secondWindow !== firstWindow)
        #expect(secondWindow.title == "Second")
        #expect(akJourneyAX(second.view).contains { $0.id == "fst.recovery.sheet.Second" && $0.name == "Second" })
        owner.dismissSheet()
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(toolbar.items.first { $0.itemIdentifier == .akSearch }?.isEnabled == true)
        owner.menuDelegate?.menuNeedsUpdate(view)
        #expect(try akRecoveryItem(view, "Refresh").isEnabled)
    }

    @Test func nativeGlobalMenuCommandsOpenTheirMatchingSheetsWithoutAProfile() async throws {
        let (suite, defaults, launcher) = try akRecoveryLauncher()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = MacAppModel(session: try await akJourneySession(), storage: nil, initial: .songs)
        let (owner, window) = try akRecoveryOwner(model, launcher)
        defer { withExtendedLifetime(owner) { window.close() } }
        let (bar, restoreMenus) = akRecoveryMenus(owner)
        defer { restoreMenus() }
        let go = try akRecoveryMenu(bar, "Go")
        let profile = try akRecoveryMenu(bar, "Profile")
        owner.fstDeselect(nil)
        #expect(window.attachedSheet == nil)
        go.performActionForItem(at: go.index(of: try akRecoveryItem(go, "Search…")))
        let search = try #require(window.attachedSheet?.contentViewController as? AKSearchSheetController)
        #expect(search.model.targets == .global)
        owner.dismissSheet()
        try await akJourneyAwait { window.attachedSheet == nil }
        profile.performActionForItem(at: profile.index(of: try akRecoveryItem(profile, "Select/Switch Profile…")))
        let picker = try #require(window.attachedSheet?.contentViewController as? AKSearchSheetController)
        #expect(picker.model.targets == .profiles)
        owner.dismissSheet()
        try await akJourneyAwait { window.attachedSheet == nil }
        owner.fstToolbarProfile(nil)
        #expect(window.attachedSheet?.contentViewController is AKSearchSheetController)
        owner.dismissSheet()
        try await akJourneyAwait { window.attachedSheet == nil }
        owner.fstNotifications(nil)
        let notifications = try #require(window.attachedSheet?.contentViewController as? AKNotificationsSheetController)
        #expect(akRecoveryView(notifications.view, "fst.notifications.no-player") != nil)
        owner.dismissSheet()
        try await akJourneyAwait { window.attachedSheet == nil }
    }

    @Test func nativePopoverFallsBackFromToolbarToContentAndReplacesItsAnchor() async throws {
        let (suite, defaults, launcher) = try akRecoveryLauncher()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = MacAppModel(session: try await akJourneySession(), storage: nil, initial: .songs)
        let (owner, window) = try akRecoveryOwner(model, launcher)
        defer { withExtendedLifetime(owner) { window.close() } }
        // AppKit needs a screen for popover placement, unlike an offscreen sheet host.
        window.center()
        window.orderFront(nil)
        try await akJourneyAwait { window.isVisible && window.screen != nil }
        let root = try #require(window.contentView)
        root.layoutSubtreeIfNeeded()
        let first = akRecoverySheet("Popover")
        owner.presentPopover(first, from: .toolbarItem(.init("fst.recovery.missing")))
        try await akJourneyAwait { first.view.window != nil }
        let firstWindow = try #require(first.view.window)
        defer { firstWindow.close() }
        #expect(firstWindow !== window && window.attachedSheet == nil)
        let anchor = NSButton(title: "Anchor", target: nil, action: nil)
        anchor.frame = NSRect(x: 24, y: 24, width: 120, height: 32)
        root.addSubview(anchor)
        let second = akRecoverySheet("Replacement")
        owner.presentPopover(second, from: .view(anchor, anchor.bounds))
        try await akJourneyAwait { second.view.window != nil }
        let secondWindow = try #require(second.view.window)
        defer { secondWindow.close() }
        #expect(secondWindow !== window && secondWindow !== firstWindow)
        #expect(akJourneyAX(second.view).contains { $0.name == "Replacement" })
        #expect(model.navigation.selected == .songs)
    }

    @Test func nativeWindowReopensWithOneBackdropAndRestoresItsNavigation() async throws {
        let (suite, defaults, launcher) = try akRecoveryLauncher()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = MacAppModel(session: try await akJourneySession(), storage: nil, initial: .leaderboards)
        let (owner, window) = try akRecoveryOwner(model, launcher)
        defer { withExtendedLifetime(owner) { window.close() } }
        let (bar, restoreMenus) = akRecoveryMenus(owner)
        defer { restoreMenus() }
        let go = try akRecoveryMenu(bar, "Go")
        let view = try akRecoveryMenu(bar, "View")
        let root = try #require(window.contentView)
        try await akJourneyAwait { akRecoveryView(root, "fst.leaderboards.card.Solo_Guitar") != nil }
        owner.fstSelectSection(try akRecoveryItem(go, "Songs"))
        #expect(model.navigation.selected == .songs)
        owner.fstSelectSection(try akRecoveryItem(go, "Leaderboards"))
        #expect(model.navigation.selected == .leaderboards)
        owner.push(.fullRankings(instrument: .lead, rankBy: "totalscore"))
        #expect(model.navigation.paths[.leaderboards]?.count == 1)
        owner.replaceTop(with: .fullRankings(instrument: .bass, rankBy: "totalscore"))
        #expect(model.navigation.paths[.leaderboards] == [.fullRankings(instrument: .bass, rankBy: "totalscore")])
        owner.fstGoBack(nil)
        #expect(model.navigation.paths[.leaderboards]?.isEmpty == true)
        owner.replaceTop(with: .fullRankings(instrument: .lead, rankBy: "totalscore"))
        #expect(model.navigation.paths[.leaderboards] == [.fullRankings(instrument: .lead, rankBy: "totalscore")])
        owner.fstGoBack(nil)
        let coordinator = model.session.backgroundCoordinator
        let token = try #require(coordinator.topToken)
        let delegate = AKApplicationDelegate(main: owner)
        #expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
        #expect(window.isReleasedWhenClosed == false)
        window.close()
        #expect(!window.isVisible && coordinator.topToken == nil)
        #expect(!owner.validateMenuItem(try akRecoveryItem(view, "Refresh")))
        #expect(!delegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false))
        #expect(window.isVisible && owner.window === window)
        #expect(owner.validateMenuItem(try akRecoveryItem(view, "Refresh")))
        #expect(model.navigation.selected == .leaderboards)
        #expect(coordinator.topToken == token)
        #expect(akJourneyAX(root).contains { $0.id == "fst.nav.leaderboards" && $0.selected })
        owner.fstSidebar(nil)
        try await akJourneyAwait { owner.sidebarCollapsed }
        owner.menuDelegate?.menuNeedsUpdate(view)
        #expect(try akRecoveryItem(view, "Show Sidebar").isEnabled)
        owner.fstSidebar(nil)
        try await akJourneyAwait { !owner.sidebarCollapsed }
        owner.menuDelegate?.menuNeedsUpdate(view)
        #expect(try akRecoveryItem(view, "Hide Sidebar").isEnabled)
        owner.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
        owner.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: window))
        window.close()
        #expect(!window.isVisible && coordinator.topToken == nil)
    }

    @Test func nativeSplitFocusPublishesOnlyTheFocusedColumnsCommands() async throws {
        let (suite, defaults, launcher) = try akRecoveryLauncher()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = MacAppModel(session: try await akJourneySession(player: true), storage: nil, initial: .rivals)
        let (owner, window) = try akRecoveryOwner(model, launcher)
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        try await akJourneyAwait { akRecoveryView(root, "fst.rivals.list") != nil }
        let leading = try #require(akRecoveryView(root, "fst.rivals.list") as? AKRivalsTable)
        #expect(window.makeFirstResponder(leading))
        #expect(owner.publishedMenus.profile?.viewRivalProfile == nil)
        owner.selectDetail(.rivalDetail(rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", name: "uwphe", scope: nil))
        try await akJourneyAwait { akRecoveryView(root, "fst.split.trailing") != nil }
        #expect(model.navigation.splitDestinations == [.rivals])
        let trailing = try #require(akRecoveryView(root, "fst.split.trailing"))
        let target = NSButton(title: "Trailing focus", target: owner, action: #selector(AKMainWindowController.fstRefresh(_:)))
        target.refusesFirstResponder = false
        trailing.addSubview(target)
        #expect(window.makeFirstResponder(target))
        #expect(owner.publishedMenus.profile?.viewRivalProfile != nil)
        #expect(window.makeFirstResponder(leading))
        #expect(owner.publishedMenus.profile?.viewRivalProfile == nil)
        #expect(window.makeFirstResponder(target))
        owner.fstCloseDetail(nil)
        #expect(model.navigation.splitDestinations.isEmpty)
        #expect(!owner.closeDetail())
        #expect(owner.publishedMenus.profile?.viewRivalProfile == nil)
        owner.fstToolbarProfile(nil)
        #expect(model.navigation.selected == .statistics)
    }
}
#endif
