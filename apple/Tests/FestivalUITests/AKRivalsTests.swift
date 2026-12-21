#if os(macOS)
import AppKit
import Foundation
import FestivalAppSupport
import FestivalCore
import Testing
@testable import FestivalUI

// MARK: - Native Rivals

@MainActor
private func akRivalsContext() -> AKContext {
    guard let preferences = AKHostedPreferences(id: UUID()) else { preconditionFailure("Unable to create isolated Rivals preferences") }
    let artwork = ArtworkCache(networkGate: .open(preferences: preferences, notificationCenter: NotificationCenter()))
    let session = FestivalSession(factory: { try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:1")!, transport: URLSessionHTTPTransport()) }, artwork: artwork, artworkSettingsStorage: preferences)
    return AKContext(model: MacAppModel(session: session, storage: nil, preferences: preferences), navigator: nil)
}

@MainActor
@Test func akRivalsRoutesCoverTheFamily() {
    let context = akRivalsContext()
    #expect(AKRivalsRoutes.root(for: .rivals, context: context) is AKRivalsController)
    #expect(AKRivalsRoutes.root(for: .compete, context: context) is AKCompeteController)
    #expect(AKRivalsRoutes.root(for: .suggestions, context: context) is AKSuggestionsController)
    #expect(AKRivalsRoutes.make(.allRivals(scope: .song(instruments: ["Solo_Guitar"])), context: context) is AKAllRivalsController)
    #expect(AKRivalsRoutes.make(.rivalDetail(rivalId: "rival", name: "Rival", scope: nil), context: context) is AKRivalDetailController)
    #expect(AKRivalsRoutes.make(.rivalry(rivalId: "rival", mode: "closest_battles", name: "Rival", scope: nil), context: context) is AKRivalryController)
    #expect(AKRivalsRoutes.root(for: .songs, context: context) == nil)
}

@MainActor
@Test func akRivalsAnonymousStateAndAccessibility() {
    let page = AKRivalsController(context: akRivalsContext())
    _ = page.view
    page.reload()
    #expect(page.toolbarActions.first?.isEnabled == false)
    #expect(page.primaryList?.selectionCount == 0)
    #expect(page.pageMenus.page?.findRival != nil)
    let choose = AKSettingsControls.find("fst.rivals.chooseProfile", in: page.view)
    #expect(choose?.accessibilityLabel() == "Choose Profile")
    #expect(choose?.accessibilityRole() == .button)
}

@MainActor
@Test func akRivalsStableSelectionUsesLogicalItemIndices() {
    let page = AKRivalsController(context: akRivalsContext())
    _ = page.view
    var activated = 0
    page.setGroups([
        AKRivalsGroup("a", title: "A", items: [
            AKRivalsItem("first", title: "First", action: { activated += 1 }),
        ]),
        AKRivalsGroup("b", title: "B", items: [
            AKRivalsItem("second", title: "Second", action: { activated += 10 }),
        ]),
    ])
    #expect(page.selectionCount == 2)
    page.selectedIndex = 1
    #expect(page.selectedItem?.id == "second")
    page.activateSelection()
    #expect(activated == 10)
    page.selectedIndex = nil
    #expect(page.selectedItem == nil)
    page.setGroups([AKRivalsGroup("b", title: "B", items: [AKRivalsItem("second", title: "Second")])])
    #expect(page.selectionCount == 1)
}

@MainActor
@Test func akRivalsMenuJumpScrollsAndReleasesWhenReturningToTheFirstGroup() async throws {
    let page = AKRivalsListController(context: akRivalsContext())
    let window = akJourneyWindow(page, size: CGSize(width: 640, height: 430))
    defer { window.close() }
    page.setGroups(["A", "B", "C"].map { group in
        AKRivalsGroup(group, title: group, items: (0..<15).map { AKRivalsItem("\(group)\($0)", title: "Rival \($0)") })
    })
    page.view.layoutSubtreeIfNeeded()
    let menu = NSMenu(title: "Quick Links")
    AKMainMenu.populateQuickLinks(menu, links: page.quickLinks, target: page, action: #selector(AKPageController.chooseQuickLink(_:)))
    menu.performActionForItem(at: 1)
    #expect(page.links.jumpTarget == "B")
    try await akJourneyAwait { page.scroll.contentView.bounds.minY > 0 && page.links.isLanded("B") }
    #expect(page.links.activeID == "B")
    page.scroll.contentView.scroll(to: NSPoint(x: 0, y: -page.scroll.contentInsets.top))
    page.scroll.reflectScrolledClipView(page.scroll.contentView)
    try await akJourneyAwait { page.scroll.contentView.bounds.minY <= 0 && page.links.activeID == "A" }
    #expect(page.links.activeID == "A")
}

@MainActor
@Test func akRivalsCardActionHasOneNamedTargetAndOpensTheCurrentGroup() throws {
    let page = AKRivalsController(context: akRivalsContext())
    let window = akJourneyWindow(page, size: CGSize(width: 560, height: 420))
    defer { window.close() }
    var opened = [String]()
    var selected = [String]()
    for group in ["Lead", "Bass"] {
        let id = "fst.rivals.\(group).view-all"
        let action = AKRivalsItem(id, title: "View All Rivals", label: "View All Rivals, \(group)",
                                  action: { opened.append(group) })
        page.setGroups([AKRivalsGroup(group, title: group, items: [AKRivalsItem("one", title: "Rival",
                                                                                action: { selected.append(group) })], action: action)])
        page.view.layoutSubtreeIfNeeded()
        let button = try #require(page.table.view(atColumn: 0, row: 2, makeIfNecessary: true) as? AKViewAllButton)
        #expect(button.accessibilityIdentifier() == id)
        #expect(button.accessibilityLabel() == "View All Rivals, \(group)")
        #expect(button.accessibilityRole() == .button && button.bounds.height >= 48)
        let image = try nativeHostedImage(button)
        var purple = 0
        nativeHostedForEachSample(image) { r, g, b in
            if b > 0.75 && r > 0.3 && r < 0.65 && g < 0.38 { purple += 1 }
        }
        #expect(purple > image.width * image.height / 32)
        page.selectedIndex = 0
        #expect(page.selectedItem?.id == "one")
        #expect(page.selectionCount == 2)
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36))
        page.table.keyDown(with: key)
        try #require(window.makeFirstResponder(page.table))
        let before = opened.count
        try akChromeKey(window, "down")
        try #require(page.selectedItem?.id == id)
        #expect(page.selectedIndex == 1 && page.copyText == nil)
        #expect(button.isAccessibilitySelected())
        #expect(opened.count == before)
        try akChromeKey(window, "return")
        try akChromeKey(window, "up")
        #expect(page.selectedItem?.id == "one" && !button.isAccessibilitySelected())
        button.performClick(nil)
        #expect(button.accessibilityPerformPress())
    }
    #expect(selected == ["Lead", "Bass"])
    #expect(opened == ["Lead", "Lead", "Lead", "Bass", "Bass", "Bass"])
}

@MainActor
@Test func akRivalsFindAndSuggestionsFilterAreNativeSheets() {
    let context = akRivalsContext()
    let find = AKRivalsRoutes.findRival(context: context)
    #expect(find is AKFindRivalController)
    #expect(find.preferredContentSize.width > 0)
    let filter = AKRivalsRoutes.suggestionsFilter(applied: .defaults(), instruments: [.lead, .bass], context: context, change: { _ in })
    #expect(filter is AKSuggestionsFilterController)
    #expect(filter.preferredContentSize.width > 0)
}

@MainActor
@Test func akRivalsSuggestionsNoPlayerHasExplicitState() {
    let page = AKSuggestionsController(context: akRivalsContext())
    _ = page.view
    page.reload()
    #expect(page.toolbarActions.isEmpty)
    #expect(page.firstRunPage == .suggestions)
    let choose = AKSettingsControls.find("fst.rivals.chooseProfile", in: page.view)
    #expect(choose?.accessibilityRole() == .button)
}

@MainActor
@Test func akRivalsCompeteAnonymousHasNativeChooseProfile() {
    let page = AKCompeteController(context: akRivalsContext())
    _ = page.view
    page.reload()
    #expect(page.firstRunPage == .compete)
    let choose = AKSettingsControls.find("fst.rivals.chooseProfile", in: page.view)
    #expect(choose?.accessibilityLabel() == "Choose Profile")
    #expect(choose?.accessibilityRole() == .button)
}

@MainActor
@Test func akRivalsFilterSwitchesApplyImmediatelyAndReset() {
    var saved = SuggestionFilterSettings.defaults()
    let sheet = AKSuggestionsFilterController(applied: saved, instruments: [.lead, .bass], context: akRivalsContext()) { saved = $0 }
    _ = sheet.view
    let picker = AKSettingsControls.find("fst.suggestions.filter.instrument-picker", in: sheet.view) as? NSPopUpButton
    #expect(picker?.itemTitles == ["Choose Instrument", "Lead", "Bass"])
    #expect(picker?.accessibilityRole() == .popUpButton)
    let lead = AKSettingsControls.find("fst.suggestions.filter.instrument.Solo_Guitar", in: sheet.view) as? AKSettingsToggle
    #expect(lead?.accessibilityRole() == .checkBox)
    #expect((lead?.accessibilityValue() as? NSNumber)?.boolValue == true)
    #expect(lead?.accessibilityPerformPress() == true)
    #expect(!saved.isInstrumentEnabled(.lead))
    #expect(saved.isInstrumentEnabled(.bass))
    let reset = AKSettingsControls.find("fst.suggestions.filter.reset", in: sheet.view) as? NSButton
    #expect(reset?.accessibilityRole() == .button)
    reset?.performClick(nil)
    #expect(!saved.isActive())
    #expect(picker?.indexOfSelectedItem == 0)
}
#endif
