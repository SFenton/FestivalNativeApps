#if os(macOS)
import AppKit
import Foundation
import Testing
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Navigation spy

@MainActor
final class AKSheetsSpy: AKNavigating {
    var sheetContext: AKContext!
    var context: AKContext { sheetContext }
    var pushed: [AppRoute] = []
    var selections: [FestivalSection] = []
    var dismissed = 0
    func push(_ route: AppRoute) { pushed.append(route) }
    func pop() {}
    func select(_ section: FestivalSection) { selections.append(section) }
    func replaceTop(with route: AppRoute) {}
    func selectDetail(_ route: AppRoute) {}
    func closeDetail() -> Bool { false }
    func presentSheet(_ controller: NSViewController) {}
    func dismissSheet() { dismissed += 1 }
    func openSettings(_ pane: SettingsPane, topic: SettingsTopic?) {}
    func showLicenses() {}
    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor) {}
}

// MARK: - Hosted AppKit sheets

@MainActor
private func akSheetsFind(_ root: NSView, _ id: String) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    for child in root.subviews {
        if let found = akSheetsFind(child, id) { return found }
    }
    return nil
}

@MainActor
private func akSheetsContext(_ session: FestivalSession, navigator: AKSheetsSpy? = nil) -> AKContext {
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, surface: .sheet)
    navigator?.sheetContext = context
    return context
}

@MainActor
@Test func akSheetsSearchScopesFocusAndKeyboardRoute() async throws {
    let session = try await akJourneySession()
    let spy = AKSheetsSpy()
    let context = akSheetsContext(session, navigator: spy)
    let sheet = try #require(AKSheets.search(context: context) as? AKSearchSheetController)
    let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
    defer { window.close() }
    let field = try #require(akSheetsFind(sheet.view, "fst.global-search.field") as? NSSearchField)
    #expect(field.accessibilityLabel() == "Search songs, players and bands")
    #expect(sheet.initialFocus() === field)
    #expect(akSheetsFind(sheet.view, "fst.global-search.scope") is NSSegmentedControl)
    #expect(akSheetsFind(sheet.view, "fst.global-search.hint")?.accessibilityLabel()?.contains("songs, players, or bands") == true)
    field.stringValue = "Fixture"
    sheet.controlTextDidChange(Notification(name: Notification.Name("AKSheetsTest")))
    try await akJourneyAwait { sheet.model.hasQuery && !sheet.model.songs.isEmpty }
    let scopes = try #require(akSheetsFind(sheet.view, "fst.global-search.scope") as? NSSegmentedControl)
    scopes.selectedSegment = 1
    // Dispatch the real action without entering segmented-control mouse tracking in SwiftPM.
    #expect(scopes.sendAction(scopes.action, to: scopes.target))
    #expect(sheet.model.scope == .songs)
    #expect(field.placeholderString == "Search songs")
    let clear = try #require((field.cell as? NSSearchFieldCell)?.cancelButtonCell)
    #expect(clear.accessibilityIdentifier() == "fst.global-search.clear")
    #expect(clear.accessibilityLabel() == "Clear Search")
    #expect(field.sendAction(clear.action, to: clear.target))
    #expect(sheet.model.query.isEmpty)
    #expect(field.stringValue.isEmpty)
    #expect(spy.pushed.isEmpty)
    sheet.open(.leaderboards)
    #expect(spy.dismissed == 1)
    #expect(spy.pushed == [.leaderboards])
}

@MainActor
@Test func akSheetsProfileUsesPlayerAndBandScopesWithoutSelectingAResult() async throws {
    let session = try await akJourneySession()
    let sheet = try #require(AKSheets.profile(context: akSheetsContext(session)) as? AKSearchSheetController)
    let window = akJourneyWindow(sheet, size: CGSize(width: 560, height: 680))
    defer { window.close() }
    #expect(sheet.model.targets == .profiles)
    #expect(sheet.model.targets.scopes == [.all, .players, .bands])
    #expect(sheet.model.scope == .all)
    #expect(akSheetsFind(sheet.view, "fst.profile.search")?.accessibilityLabel() == "Search players and bands")
    #expect(akSheetsFind(sheet.view, "fst.profile.hint")?.accessibilityLabel()?.contains("players or bands") == true)
    #expect(akSheetsFind(sheet.view, "fst.profile.deselect")?.isHidden == true)
    #expect(session.selectedPlayer == nil)
}

/// Disappearance resets the last run too, so reopening and typing the same query starts it again.
@MainActor
@Test func akSheetsSearchReappearanceRerunsTheSameQuery() async throws {
    let session = try globalSearchTestSession(GlobalSearchTestTransport())
    let sheet = try #require(AKSheets.search(context: akSheetsContext(session)) as? AKSearchSheetController)
    let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
    defer { window.close() }
    let field = try #require(akSheetsFind(sheet.view, "fst.global-search.field") as? NSSearchField)
    func enterQuery() {
        field.stringValue = "Alpha"
        sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }
    enterQuery()
    try await akJourneyAwait { sheet.model.songState == .ready && !sheet.model.songs.isEmpty }
    #expect(sheet.model.songs.map(\.title) == ["Alpha"])
    sheet.viewDidDisappear()
    #expect(sheet.model.query.isEmpty && sheet.model.songs.isEmpty)
    sheet.viewDidAppear()
    enterQuery()
    try await akJourneyAwait {
        sheet.model.songState == .ready && !sheet.model.songs.isEmpty && !sheet.model.isSearching
            && akSheetsFind(sheet.view, "fst.global-search.results")?.isHidden == false
    }
    #expect(sheet.model.songs.map(\.title) == ["Alpha"])
    #expect(akSheetsFind(sheet.view, "fst.global-search.results")?.isHidden == false)
}

@MainActor
@Test func akSheetsSearchWideCardsKeepSectionOrderAndKeyboardSelection() async throws {
    let context = akSheetsContext(try await akJourneySession())
    let sheet = try #require(AKSheets.search(context: context) as? AKSearchSheetController)
    let window = akJourneyWindow(sheet, size: CGSize(width: 880, height: 640))
    defer { window.close() }
    #expect(sheet.resizable)
    let table = AKSheetsTable()
    table.allowsColumns = true
    table.reflow.reduceMotion = { false }
    table.frame = CGRect(x: 0, y: 0, width: 880, height: 500)
    sheet.view.addSubview(table)
    table.layout()
    let results = (1...3).map { PlayerSearchResult(accountId: "fixture-\($0)", displayName: "Fixture \($0)") }
    table.setRows([.header("Players", "fst.global-search.section.players")]
        + results.map { .player($0, "fst.global-search.result.player") })
    var opened: [String] = []
    table.activated = { opened.append($0.identity) }
    sheet.view.layoutSubtreeIfNeeded()
    #expect(table.table.tableColumns.count == 2)
    #expect(table.numberOfRows(in: table.table) == 3)
    #expect(table.tableView(table.table, shouldSelectRow: 0) == false)
    #expect(table.tableView(table.table, rowViewForRow: 0) != nil)
    #expect(table.tableView(table.table, shouldSelectRow: 1))
    #expect(table.tableView(table.table, shouldSelectRow: 2))
    #expect(table.tableView(table.table, rowViewForRow: 1) == nil)
    try #require(table.focusFirstResult())
    try akChromeKey(window, "right")
    let left = try #require(table.table.view(atColumn: 0, row: 1, makeIfNecessary: true))
    let right = try #require(table.table.view(atColumn: 1, row: 1, makeIfNecessary: true))
    #expect(!left.isAccessibilitySelected())
    #expect(right.isAccessibilitySelected())
    #expect(right.accessibilityLabel() == "Fixture 2")
    let wideOrder = akJourneyReachableAX(table).filter { $0.id.hasPrefix("fst.global-search.") }
    #expect(wideOrder.map(\.name) == ["Players", "Fixture 1", "Fixture 2", "Fixture 3"])
    #expect(wideOrder.filter(\.selected).map(\.name) == ["Fixture 2"])
    let heading = try #require(akSheetsFind(table, "fst.global-search.section.players"))
    let caption = try #require(heading.subviews.compactMap { $0 as? NSTextField }.first { !$0.isHidden })
    #expect(caption.frame.height >= caption.intrinsicContentSize.height)
    #expect(heading.bounds.contains(caption.frame))
    #expect(opened.isEmpty)
    table.frame = CGRect(x: 0, y: 0, width: 620, height: 680)
    table.layout()
    #expect(table.table.tableColumns.count == 1)
    #expect(table.numberOfRows(in: table.table) == 4)
    #expect(table.table.selectedRow == 2)
    let moved = try #require(table.table.view(atColumn: 0, row: 2, makeIfNecessary: true))
    #expect(moved.isAccessibilitySelected())
    let narrowHeader = try #require(table.table.view(atColumn: 0, row: 0, makeIfNecessary: true))
    let narrowCaption = try #require(narrowHeader.subviews.compactMap { $0 as? NSTextField }.first { !$0.isHidden })
    #expect(narrowCaption.frame.height >= narrowCaption.intrinsicContentSize.height)
    #expect(akJourneyReachableAX(table).filter { $0.id.hasPrefix("fst.global-search.") }.map(\.name) == wideOrder.map(\.name))
    #expect(moved.layer?.animation(forKey: AKReflow.key)?.duration == 0.3)
    try akChromeKey(window, "return")
    #expect(opened == ["player.fixture-2"])
    table.reflow.reduceMotion = { true }
    table.frame.size = CGSize(width: 880, height: 500)
    table.layout()
    let settled = try #require(table.table.view(atColumn: 1, row: 1, makeIfNecessary: true))
    #expect(settled.isAccessibilitySelected())
    #expect(settled.layer?.animation(forKey: AKReflow.key) == nil)
    table.setRows([.player(results[2], "fst.global-search.result.player")])
    #expect(akJourneyReachableAX(table).filter { $0.id.hasPrefix("fst.global-search.") }.map(\.name) == ["Fixture 3"])
    try akChromeKey(window, "return")
    #expect(table.table.selectedRow == -1)
    #expect(opened.count == 1)
}

/// Re-chunking results preserves the top visible identity instead of its physical row number.
@MainActor
@Test func akSheetsReflowKeepsScrolledResultAndItsOffset() throws {
    let sheet = NSViewController()
    let results = AKSheetsTable()
    results.allowsColumns = true
    sheet.view = results
    let window = akJourneyWindow(sheet, size: CGSize(width: 880, height: 400))
    defer { window.close() }
    results.setRows((0..<40).map { index in
        .player(PlayerSearchResult(accountId: "id-\(index)", displayName: "Player \(index)"), "player-\(index)")
    })
    results.layoutSubtreeIfNeeded()
    let table = results.table
    try #require(table.tableColumns.count == 2)
    let clip = results.scroll.contentView
    clip.scroll(to: NSPoint(x: 0, y: table.rect(ofRow: 5).minY + 5))
    results.scroll.reflectScrolledClipView(clip)
    let offset = table.visibleRect.minY - table.rect(ofRow: 5).minY
    for (width, row) in [(CGFloat(620), 10), (CGFloat(880), 5)] {
        sheet.preferredContentSize = NSSize(width: width, height: 400)
        window.setContentSize(sheet.preferredContentSize)
        window.layoutIfNeeded()
        results.layoutSubtreeIfNeeded()
        #expect(table.rows(in: table.visibleRect).location == row)
        #expect(abs(table.visibleRect.minY - table.rect(ofRow: row).minY - offset) < 1)
        let first = try #require(table.view(atColumn: 0, row: row, makeIfNecessary: true))
        #expect(first.accessibilityIdentifier() == "player-10")
    }
}

/// Reentering from the field after visiting the right column must not open the second player.
@MainActor
@Test func akSheetsFieldDownResetsTheLogicalColumnBeforeReturn() async throws {
    let spy = AKSheetsSpy()
    let context = akSheetsContext(try await akJourneySession(), navigator: spy)
    let sheet = try #require(AKSheets.search(context: context) as? AKSearchSheetController)
    let window = akJourneyWindow(sheet, size: CGSize(width: 880, height: 640))
    defer { window.close() }
    let table = try #require(akSheetsFind(sheet.view, "fst.sheet.results") as? AKSheetsTable)
    let field = try #require(sheet.initialFocus() as? NSSearchField)
    let scopes = try #require(akSheetsFind(sheet.view, "fst.global-search.scope") as? NSSegmentedControl)
    scopes.selectedSegment = try #require(sheet.model.targets.scopes.firstIndex(of: .players))
    try #require(scopes.sendAction(scopes.action, to: scopes.target))
    field.stringValue = "Fixture Player"
    sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    try await akJourneyAwait { !table.isHidden && table.rows.filter(\.activatable).count == 2 }
    sheet.view.layoutSubtreeIfNeeded()
    try #require(table.table.tableColumns.count == 2)
    func enterResults() throws {
        try #require(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        try #require(sheet.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        try #require(window.firstResponder === table.table)
    }
    try enterResults()
    try akChromeKey(window, "right")
    let row = table.table.selectedRow
    let right = try #require(table.table.view(atColumn: 1, row: row, makeIfNecessary: true))
    #expect(right.isAccessibilitySelected())
    try akChromeKey(window, "escape")
    #expect(table.table.selectedRow == -1)
    try enterResults()
    let left = try #require(table.table.view(atColumn: 0, row: row, makeIfNecessary: true))
    #expect(left.isAccessibilitySelected())
    #expect(!right.isAccessibilitySelected())
    #expect(spy.pushed.isEmpty)
    try akChromeKey(window, "return")
    #expect(spy.pushed == [.player(accountId: "fixture-player-1", displayName: "Fixture Player 1")])
    #expect(spy.dismissed == 1)
}

@MainActor
@Test func akSheetsNotificationAnonymousStateAndCloseAreNative() async throws {
    let session = try await akJourneySession()
    let spy = AKSheetsSpy()
    let sheet = try #require(AKSheets.notifications(context: akSheetsContext(session, navigator: spy)) as? AKNotificationsSheetController)
    let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
    defer { window.close() }
    let state = try #require(akSheetsFind(sheet.view, "fst.notifications.no-player"))
    #expect(state.accessibilityLabel() == "Choose a Profile. Select a profile to see your notifications.")
    #expect(akJourneyAX(sheet.view).filter { $0.id == "fst.notifications.no-player" }.map(\.name)
        == ["Choose a Profile. Select a profile to see your notifications."])
    #expect(akSheetsFind(sheet.view, "fst.notifications.close")?.accessibilityLabel() == "Close")
    sheet.closeSheet()
    #expect(spy.dismissed == 1)
}

@MainActor
@Test func akSheetsGuideReplayKeepsUngatedSlidesAndMarksOnlyViewed() async throws {
    let session = try await akJourneySession()
    let context = akSheetsContext(session)
    let sheet = try #require(AKSheets.replayFirstRun(page: .songs, context: context) as? AKFirstRunSheetController)
    let window = akJourneyWindow(sheet, size: CGSize(width: 520, height: 680))
    defer { window.close() }
    sheet.viewWillAppear()
    #expect(sheet.slides.map(\.id) == FirstRunCatalog.slides(for: .songs).map(\.id))
    #expect(sheet.index == 0)
    #expect(akSheetsFind(sheet.view, "fst.first-run.back")?.isHidden == true)
    #expect(akSheetsFind(sheet.view, "fst.first-run.next")?.accessibilityLabel() == "Next")
    sheet.show(1)
    #expect(sheet.index == 1)
    #expect(akSheetsFind(sheet.view, "fst.first-run.back")?.isHidden == false)
    sheet.show(sheet.slides.count - 1)
    #expect(akSheetsFind(sheet.view, "fst.first-run.done")?.accessibilityLabel() == "Done")
    let dots = try #require(akSheetsFind(sheet.view, "fst.first-run.dots"))
    #expect(dots.accessibilityValue() as? String == "\(sheet.slides.count) of \(sheet.slides.count)")
    #expect(dots.accessibilityPerformDecrement())
    #expect(sheet.index == sheet.slides.count - 2)
    sheet.closeSheet()
    #expect(context.session.firstRunCenter.activeKey == nil)
    let recorded = Set(context.session.firstRunCenter.store.load().keys)
    #expect(recorded.isSuperset(of: [sheet.slides[0].id, sheet.slides[1].id, sheet.slides[sheet.slides.count - 1].id, sheet.slides[sheet.slides.count - 2].id]))
}

@MainActor
@Test func akSheetsWhatsNewKeepsNativeScrollAndDismissibleActions() async throws {
    let session = try await akJourneySession()
    let spy = AKSheetsSpy()
    let context = akSheetsContext(session, navigator: spy)
    #expect(AKSheets.whatsNew(context: context) is AKWhatsNewSheetController)
    let suite = "fst.tests.ak-sheets.whats-new.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: defaults), environment: [:])
    let sheet = AKWhatsNewSheetController(context: context, launcher: launcher)
    let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
    defer { window.close() }
    #expect(akSheetsFind(sheet.view, "fst.whats-new.close")?.accessibilityLabel() == "Close")
    #expect(akSheetsFind(sheet.view, "fst.whats-new.dismiss")?.accessibilityLabel() == "Dismiss")
    #expect(akSheetsFind(sheet.view, "fst.whats-new.item") != nil)
    let close = try #require(akSheetsFind(sheet.view, "fst.whats-new.close") as? NSButton)
    #expect(close.frame.height >= 28)
    sheet.closeSheet()
    #expect(spy.dismissed == 1)
}
#endif
