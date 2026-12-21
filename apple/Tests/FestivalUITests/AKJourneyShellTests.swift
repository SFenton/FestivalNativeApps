#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Native shell

@Suite(.serialized)
struct AKJourneyShellTests {

/// The real native shell, retained offscreen. The legacy `MacShellHostedTests` is not AppKit evidence.
@MainActor
private func akShell(player: Bool, initial: MacDestination = .songs) async throws
    -> (AKMainWindowController, NSWindow, MacAppModel) {
    let model = MacAppModel(session: try await akJourneySession(player: player), storage: nil, initial: initial)
    let controller = AKMainWindowController(model: model)
    let window = try #require(controller.window)
    window.isReleasedWhenClosed = false
    window.orderOut(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    return (controller, window, model)
}

/// The native shell exposes one selected named sidebar row and the selected-player footer.
@MainActor
@Test func akJourneyShellSidebarAndFooter() async throws {
    let (controller, window, model) = try await akShell(player: true, initial: .leaderboards)
    defer { withExtendedLifetime(controller) { window.close() } }
    let root = try #require(window.contentView)
    let initial = akJourneyAX(root, includeSubviews: false)
    #expect(initial.contains { $0.id == "fst.nav.leaderboards" }, "\(initial.prefix(20).map { "\($0.id):\($0.role):\($0.isElement)" })")
    try await akJourneyAwait {
        let nodes = akJourneyAX(window.contentView!, includeSubviews: false)
        return nodes.contains { $0.id == "fst.nav.leaderboards" && $0.isElement && $0.selected }
            && nodes.contains { $0.id == "fst.profile.sidebar.name" && $0.isElement }
    }
    let nodes = akJourneyAX(try #require(window.contentView), includeSubviews: false)
    let hideShop = !model.navigation.visible.contains(.shop)
    let destinations = MacSidebarPolicy.destinations(hasPlayer: true, hideShop: hideShop)
    let navigation = nodes.filter { $0.id.hasPrefix("fst.nav.") && $0.isElement }
    #expect(navigation.map(\.id) == destinations.map(\.accessibilityIdentifier))
    #expect(navigation.filter(\.selected).map(\.id) == ["fst.nav.leaderboards"])
    #expect(navigation.allSatisfy { $0.role == "AXRow" && !$0.name.isEmpty })
    let selected = try #require(navigation.first { $0.selected })
    #expect(selected.name == "Leaderboards")
    #expect(nodes.contains { $0.id == "fst.profile.sidebar.name" && $0.isElement && $0.role == "AXButton"
        && $0.name == "Profile: Fixture Player 1. Show Statistics" })
    #expect(nodes.contains { $0.id == "fst.profile.sidebar.deselect" && $0.isElement && $0.role == "AXButton"
        && $0.name == "Deselect Profile" })
    #expect(akJourneyNamedControls(nodes).isEmpty)
    controller.select(.statistics)
    #expect(model.navigation.selected == .statistics)
    model.session.deselectPlayer()
    try await akJourneyAwait {
        akJourneyAX(window.contentView!, includeSubviews: false).contains {
            $0.id == "fst.nav.songs" && $0.isElement && $0.selected
        }
    }
    let anonymous = akJourneyAX(try #require(window.contentView), includeSubviews: false)
    #expect(!anonymous.contains { $0.id == "fst.nav.statistics" })
    #expect(!anonymous.contains { $0.id == "fst.nav.suggestions" })
    #expect(anonymous.filter { $0.id.hasPrefix("fst.nav.") && $0.isElement }.map(\.id)
        == MacSidebarPolicy.destinations(hasPlayer: false, hideShop: hideShop).map(\.accessibilityIdentifier))
    #expect(anonymous.filter { $0.id.hasPrefix("fst.nav.") && $0.isElement && $0.selected }.map(\.id) == ["fst.nav.songs"])
    #expect(anonymous.contains { $0.id == "fst.profile.sidebar.select" && $0.isElement && $0.role == "AXButton"
        && $0.name == "Select Profile" })
    #expect(!anonymous.contains { $0.id == "fst.profile.sidebar.deselect" || $0.id == "fst.profile.sidebar.name" })
}

/// Replaces the baseline-failing legacy toolbar test with a real native AppKit toolbar.
@MainActor
@Test func akJourneyToolbarItemsAreLabelled() async throws {
    for player in [false, true] {
        let (controller, window, _) = try await akShell(player: player)
        defer { withExtendedLifetime(controller) { window.close() } }
        try await akJourneyAwait { window.toolbar?.items.contains { $0.label == "Sort" } == true }
        let items = try #require(window.toolbar?.items)
        let labels = items.filter { !$0.label.isEmpty }.map(\.label)
        #expect(labels.contains("Sort") && labels.contains("Filter") && labels.contains("Search Festival"))
        #expect(labels.contains(player ? "Show Statistics for Fixture Player 1" : "Select Profile"))
        #expect(labels.contains("Notifications") == player)
        #expect(Set(labels).count == labels.count)
        for item in items where !item.label.isEmpty && !(item is NSSearchToolbarItem) {
            #expect(!(item.toolTip ?? "").isEmpty, "\(item.label) has a tooltip")
        }
        #expect(akJourneyAX(try #require(window.contentView), includeSubviews: false).contains {
            $0.id == "fst.songs.search" && $0.isElement && $0.role == "AXSearchField" && $0.name == "Filter Songs"
        })
        _ = try akJourneyBitmap(window, name: player ? "toolbar-player" : "toolbar-anonymous")
    }
}

/// The visual cap does not truncate the VoiceOver name or leak across deselection.
@MainActor
@Test func akJourneyBellTracksVisibleUnreadAndSelection() async throws {
    let fixture = await scrollingNotificationsSession(newCount: 11, olderCount: 2)
    defer { forgetScrollingAccount(fixture.accountId) }
    let owner = AKMainWindowController(model: MacAppModel(session: fixture.session, storage: nil))
    defer { owner.close() }
    let toolbar = try #require(owner.window?.toolbar)
    let bell = try #require(toolbar.items.first { $0.itemIdentifier.rawValue == "fst.toolbar.notifications" })
    #expect(bell.label == "Notifications, 11 unread")
    if #available(macOS 26, *) { #expect(bell.badge?.text == "9+") }
    let center = fixture.session.notificationsCenter
    center.markSeen(center.unreadIds)
    try await akJourneyAwait { bell.label == "Notifications" }
    if #available(macOS 26, *) { #expect(bell.badge == nil) }
    fixture.session.deselectPlayer()
    try await akJourneyAwait { !toolbar.items.contains { $0.label == "Notifications" } }
}

/// Replaces the baseline-failing legacy split toolbar test: native Close and Back are
/// distinct, labelled and tooltipped, and the leading column never leaks a second Back.
@MainActor
@Test func akJourneySplitToolbarNamesClose() async throws {
    let (controller, window, model) = try await akShell(player: true, initial: .rivals)
    defer { withExtendedLifetime(controller) { window.close() } }
    model.navigation.paths[.rivals] = [
        .allRivals(scope: .song(instruments: ["Solo_Guitar"])),
        .rivalDetail(rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", name: "uwphe", scope: nil),
    ]
    try await akJourneyAwait { window.toolbar?.items.contains { $0.label == "Close" } == true }
    let items = try #require(window.toolbar?.items)
    let close = try #require(items.first { $0.label == "Close" })
    let back = try #require(items.first { $0.label == "Back" })
    #expect(close.toolTip == "Close (Esc)")
    #expect(back.toolTip == "Back (⌘[)")
    #expect(items.filter { $0.label == "Close" }.count == 1)
    #expect(items.filter { $0.label == "Back" }.count == 1)
    let nodes = akJourneyAX(try #require(window.contentView), includeSubviews: false)
    #expect(nodes.contains { $0.id == "fst.split.trailing" && $0.isElement && $0.role == "AXGroup" })
    #expect(!nodes.contains { $0.id == "fst.split.divider" })
}

/// The native shell's minimum window remains a single push stack; resizing re-applies
/// the on-demand split at the actual content width, not the outer window width.
@MainActor
@Test func akJourneyShellResizeAndPushPolicy() async throws {
    let (controller, window, model) = try await akShell(player: true, initial: .rivals)
    defer { withExtendedLifetime(controller) { window.close() } }
    model.navigation.paths[.rivals] = [
        .rivalDetail(rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", name: "uwphe", scope: nil),
    ]
    try await akJourneyAwait { akJourneyAX(window.contentView!, includeSubviews: false).contains { $0.id == "fst.split.trailing" && $0.isElement } }
    window.setContentSize(MacWindowMetrics.minimum)
    window.contentView?.layoutSubtreeIfNeeded()
    try await akJourneyAwait { !akJourneyAX(window.contentView!, includeSubviews: false).contains { $0.id == "fst.split.trailing" } }
    #expect(model.navigation.paths[.rivals]?.count == 1)
    window.setContentSize(MacWindowMetrics.defaultSize)
    window.contentView?.layoutSubtreeIfNeeded()
    try await akJourneyAwait { akJourneyAX(window.contentView!, includeSubviews: false).contains { $0.id == "fst.split.trailing" && $0.isElement } }
}

/// Navigation and async page content must never resize the shell or collapse its sidebar.
@MainActor
@Test func akJourneyNavigationKeepsWindowSizeAndSidebar() async throws {
    let (controller, window, model) = try await akShell(player: true)
    defer { withExtendedLifetime(controller) { window.close() } }
    window.setContentSize(MacWindowMetrics.defaultSize)
    window.contentView?.layoutSubtreeIfNeeded()
    let initial = window.frame.size
    controller.select(.leaderboards)
    try await akJourneyAwait { akJourneyAX(window.contentView!, includeSubviews: false).contains { $0.id == "fst.leaderboards.card.Solo_Guitar" } }
    #expect(window.frame.size == initial)
    #expect(akJourneyAX(try #require(window.contentView), includeSubviews: false).contains { $0.id == "fst.nav.leaderboards" && $0.isElement && $0.selected })
    controller.push(.fullRankings(instrument: .lead, rankBy: RankingMetric.totalscore.rawValue))
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(window.frame.size == initial)
    #expect(model.navigation.paths[.leaderboards]?.count == 1)
    controller.pop()
    #expect(window.frame.size == initial)

    window.setContentSize(NSSize(width: 800, height: 600))
    window.contentView?.layoutSubtreeIfNeeded()
    let narrow = window.frame.size
    controller.select(.statistics)
    try await akJourneyAwait {
        akJourneyAX(window.contentView!, includeSubviews: false).contains {
            $0.isElement && $0.role == "AXHeading" && $0.name == "Global Statistics"
        }
    }
    #expect(window.frame.size == narrow)
    #expect(akJourneyAX(try #require(window.contentView), includeSubviews: false).contains { $0.id == "fst.nav.statistics" && $0.isElement && $0.selected })
    controller.select(.songs)
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(window.frame.size == narrow)
    #expect(akJourneyAX(try #require(window.contentView), includeSubviews: false).contains { $0.id == "fst.nav.songs" && $0.isElement && $0.selected })
}

/// Down from an empty native Songs filter reaches the first row; Return opens it,
/// and Back restores the same selection without changing the shell's size.
@MainActor
@Test func akJourneySongsRoutedKeysOpenAndRestoreTheSelectedRow() async throws {
    let (controller, window, model) = try await akShell(player: true)
    defer { withExtendedLifetime(controller) { window.close() } }
    window.setContentSize(MacWindowMetrics.defaultSize)
    window.contentView?.layoutSubtreeIfNeeded()
    let size = window.frame.size
    let root = try #require(window.contentView)
    try await akJourneyAwait {
        akJourneyViews(root).compactMap { $0 as? NSCollectionView }.contains { collection in
            collection.accessibilityIdentifier() == "fst.songs.list" && collection.numberOfSections > 0
                && (0..<collection.numberOfSections).contains { collection.numberOfItems(inSection: $0) > 0 }
        }
    }
    let list = try #require(akJourneyViews(root).compactMap { $0 as? NSCollectionView }
        .first { $0.accessibilityIdentifier() == "fst.songs.list" })
    let section = try #require((0..<list.numberOfSections).first { list.numberOfItems(inSection: $0) > 0 })
    let field = try #require(akJourneyViews(root).compactMap { $0 as? NSSearchField }
        .first { $0.accessibilityIdentifier() == "fst.songs.search" })
    #expect(window.makeFirstResponder(field))
    akJourneyKey(window, "down")
    #expect(list.selectionIndexPaths == [IndexPath(item: 0, section: section)])
    #expect(window.firstResponder === list)
    #expect(model.navigation.paths[.songs]?.isEmpty ?? true)
    akJourneyKey(window, "return")
    try await akJourneyAwait { model.navigation.paths[.songs]?.count == 1 }
    if case .songDetail? = model.navigation.paths[.songs]?.first {} else { Issue.record("Return did not open Song Detail") }
    #expect(window.frame.size == size)
    controller.pop()
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(list.selectionIndexPaths == [IndexPath(item: 0, section: section)])
    #expect(window.frame.size == size)
    field.stringValue = "fixture"
    #expect(window.makeFirstResponder(field))
    akJourneyKey(window, "down")
    #expect(window.firstResponder !== list)
    #expect(model.navigation.paths[.songs]?.isEmpty ?? true)
}

/// The window fallback still routes a key when no native field or table is focused.
@MainActor
@Test func akJourneyUnclaimedWindowKeysRouteToTheCurrentList() async throws {
    let (controller, window, model) = try await akShell(player: true, initial: .rivals)
    defer { withExtendedLifetime(controller) { window.close() } }
    let root = try #require(window.contentView)
    try await akJourneyAwait { akJourneyAX(root, includeSubviews: false).contains { $0.id.hasPrefix("fst.rivals.row.") && $0.isElement } }
    let list = try #require(akJourneyViews(root).compactMap { $0 as? NSTableView }
        .first { $0.accessibilityIdentifier() == "fst.rivals.list" })
    #expect(window.makeFirstResponder(nil))
    #expect(window.firstResponder == nil || window.firstResponder === window)
    akJourneyKey(window, "down")
    #expect(window.firstResponder === list)
    #expect(list.selectedRow >= 0)
    #expect(model.navigation.paths[.rivals]?.isEmpty ?? true)
    akJourneyKey(window, "return")
    try await akJourneyAwait { model.navigation.paths[.rivals]?.isEmpty == false }
}

/// A native list handles arrows and Return through its window; Escape closes an
/// unopened highlight and, in a split, the selected detail without losing the path.
@MainActor
@Test func akJourneyKeyboardNativeSelectionAndReturn() async throws {
    let (controller, window, model) = try await akShell(player: true, initial: .rivals)
    defer { withExtendedLifetime(controller) { window.close() } }
    try await akJourneyAwait { akJourneyAX(window.contentView!, includeSubviews: false).contains { $0.id == "fst.rivals.list" } }
    let list = try #require(window.contentView?.subviews.flatMap { akJourneyViews($0) }.compactMap { $0 as? NSTableView }
        .first { $0.accessibilityIdentifier() == "fst.rivals.list" })
    try await akJourneyAwait { akJourneyAX(list, includeSubviews: false).filter { $0.id.hasPrefix("fst.rivals.row.") && $0.isElement }.count >= 2 }
    #expect(window.makeFirstResponder(list))
    for key in [125, 125, 36] as [UInt16] {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try #require(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: key == 125 ? [.function, .numericPad] : [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: key == 36 ? "\r" : String(UnicodeScalar(UInt16(NSDownArrowFunctionKey))!),
                charactersIgnoringModifiers: key == 36 ? "\r" : String(UnicodeScalar(UInt16(NSDownArrowFunctionKey))!),
                isARepeat: false, keyCode: key
            ))
            window.sendEvent(event)
        }
    }
    try await akJourneyAwait { model.navigation.paths[.rivals]?.isEmpty == false }
    #expect(model.navigation.paths[.rivals]?.count == 1)
    akJourneyKey(window, "escape")
    #expect(model.navigation.paths[.rivals]?.isEmpty == true)
    #expect(!akJourneyAX(try #require(window.contentView), includeSubviews: false).contains { $0.id == "fst.split.trailing" })
}

/// Sends the same native key-down/key-up pair as the Debug shell.
@MainActor
private func akJourneyKey(_ window: NSWindow, _ name: String) {
    guard let key = MacDebugHooks.keyEvent(named: name) else { Issue.record("Unknown key"); return }
    let modifiers: NSEvent.ModifierFlags = key.keyCode >= 115 && key.keyCode <= 126 ? [.function, .numericPad] : []
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        guard let event = NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: key.characters, charactersIgnoringModifiers: key.characters, isARepeat: false, keyCode: key.keyCode
        ) else { Issue.record("Key event unavailable"); return }
        window.sendEvent(event)
    }
}

/// The native view hierarchy, independent of a framework host.
@MainActor
private func akJourneyViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(akJourneyViews) }
}
#endif
