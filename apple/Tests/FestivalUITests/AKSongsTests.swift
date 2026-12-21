#if os(macOS)
import AppKit
import Foundation
import Testing
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Native Songs and Shop

@MainActor
private func akSongsButton(_ view: NSView, _ id: String) -> NSButton? {
    if let button = view as? NSButton, button.accessibilityIdentifier() == id { return button }
    return view.subviews.lazy.compactMap { akSongsButton($0, id) }.first
}

@MainActor
private func akSongsEntry(_ id: String) -> AKSongsEntry {
    AKSongsEntry(id: id, title: id.capitalized, subtitle: "Fixture Artist", detail: nil, artwork: nil,
                 highlight: nil, showsShopMembership: false, action: nil, actionID: nil,
                 identifier: "fst.songs.row.\(id)", accessibility: "\(id.capitalized), Fixture Artist")
}

@MainActor
@Test(arguments: [460, 780])
func akSongsCardsKeepStatusAndActionsClearOfLongTitles(width: Int) throws {
    let list = AKSongsList(identifier: "fst.songs.list")
    let controller = NSViewController()
    controller.view = list
    let window = akJourneyWindow(controller, size: CGSize(width: width, height: 240))
    defer { window.close() }
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let title = String(repeating: "Long song title ", count: 8)
    let detail = String(repeating: "Lead, scored · Bass, no score ", count: 4)
    let entries = [ShopHighlight.leavingTomorrow, nil].enumerated().map { index, highlight in
        AKSongsEntry(id: "\(index)", title: title, subtitle: "Fixture Artist", detail: detail, artwork: nil,
                     highlight: highlight, showsShopMembership: true, action: "Invalid Score",
                     actionID: "warning.\(index)", identifier: "song.\(index)", accessibility: "\(title), \(detail)")
    }
    list.update([AKSongsGroup(id: "", title: "", entries: entries)], session: session)
    list.layoutSubtreeIfNeeded()
    let collection = try #require(list.scrollView.documentView as? NSCollectionView)
    for (index, text) in ["Leaving Tomorrow", "In Item Shop"].enumerated() {
        let card = try #require(collection.item(at: IndexPath(item: index, section: 0))?.view)
        let labels = card.subviews.compactMap { $0 as? NSTextField }
        let status = try #require(labels.first { $0.stringValue == text && !$0.isHidden })
        let action = try #require(akSongsButton(card, "warning.\(index)"))
        #expect(!status.frame.intersects(action.frame))
        #expect(status.frame.width >= status.fittingSize.width)
        #expect(action.frame.height >= 24 && action.accessibilityLabel() == "Invalid Score")
        for label in labels where label !== status {
            #expect(label.frame.width > 0 && !label.frame.intersects(status.frame) && !label.frame.intersects(action.frame))
        }
        #expect(labels.first { $0.stringValue == detail }?.toolTip == detail)
        #expect(card.accessibilityLabel()?.contains(detail) == true)
    }
    _ = try akJourneyBitmap(window, name: "songs-status-\(width)")
}

@MainActor
@Test func akSongsListKeepsIdentityAndActivatesOnlyTheSelection() async throws {
    let session = try await akJourneySession()
    let list = AKSongsList(identifier: "fst.songs.list")
    let controller = NSViewController()
    controller.view = list
    let window = akJourneyWindow(controller, size: CGSize(width: 900, height: 520))
    defer { window.close() }
    list.update([AKSongsGroup(id: "", title: "", entries: [akSongsEntry("pulse"), akSongsEntry("orbit")])], session: session)
    list.selectedIndex = 1
    var opened: [String] = []
    list.onActivate = { opened.append($0) }
    list.update([AKSongsGroup(id: "", title: "", entries: [akSongsEntry("orbit"), akSongsEntry("pulse")])], session: session)
    #expect(list.selectionCount == 2)
    #expect(list.selectedIndex == 0)
    #expect(list.copyText == "Orbit")
    let collection = try #require(list.scrollView.documentView as? NSCollectionView)
    let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
        isARepeat: false, keyCode: 36))
    collection.keyDown(with: key)
    #expect(opened == ["orbit"])
    list.selectedIndex = nil
    list.activateSelection()
    #expect(opened == ["orbit"])
    let nodes = akJourneyAX(list)
    #expect(nodes.contains { $0.id == "fst.songs.row.pulse" && $0.role == "AXButton" && $0.name.contains("Pulse") })
}

@MainActor
@Test(arguments: [false, true])
func akSongsRefreshPreservesReadingOffsetAndExplicitResetClearsSelection(grid: Bool) throws {
    let list = AKSongsList(identifier: grid ? "fst.shop.list" : "fst.songs.list")
    let controller = NSViewController()
    controller.view = list
    let window = akJourneyWindow(controller, size: CGSize(width: 640, height: 350))
    defer { window.close() }
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let entries = (0..<80).map { akSongsEntry("item\($0)") }
    let scroll = list.scrollView
    let collection = try #require(scroll.documentView as? NSCollectionView)
    func origin(_ index: Int) throws -> CGFloat {
        let path = IndexPath(item: index, section: 0)
        return try #require(collection.collectionViewLayout?.layoutAttributesForItem(at: path)?.frame.minY)
    }
    list.update([AKSongsGroup(id: "", title: "", entries: entries)], session: session, grid: grid)
    list.layoutSubtreeIfNeeded()
    list.selectedIndex = 21
    scroll.contentView.scroll(to: NSPoint(x: 0, y: try origin(20) + 13))
    scroll.reflectScrolledClipView(scroll.contentView)
    list.layoutSubtreeIfNeeded()
    let refreshed = [AKSongsGroup(id: "", title: "", entries: [akSongsEntry("new"), akSongsEntry("new2")] + entries)]
    list.update(refreshed, session: session, grid: grid)
    list.layoutSubtreeIfNeeded()
    #expect(try origin(22) - scroll.contentView.bounds.minY == -13)
    #expect(list.selectedIndex == 23 && list.copyText == "Item21")
    let item = try #require(collection.item(at: IndexPath(item: 23, section: 0)))
    #expect(item.isSelected && item.view.accessibilityIdentifier() == "fst.songs.row.item21")
    #expect(item.view.isAccessibilitySelected())
    list.update(refreshed, session: session, grid: grid, reset: true)
    #expect(scroll.contentView.bounds.minY == 0)
    #expect(collection.selectionIndexPaths.isEmpty && list.selectedIndex == nil)
}

@MainActor
@Test func akSongsScrollReportsOnlySectionChangesAndInvalidatesOnReorder() throws {
    let list = AKSongsList(identifier: "fst.songs.list")
    let controller = NSViewController()
    controller.view = list
    let window = akJourneyWindow(controller, size: CGSize(width: 640, height: 320))
    defer { window.close() }
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let groups = ["A", "B"].map { id in
        AKSongsGroup(id: id, title: id, entries: (0..<20).map { akSongsEntry("\(id)\($0)") })
    }
    var landed = [String]()
    list.onSection = { landed.append($0) }
    let scroll = list.scrollView
    let collection = try #require(scroll.documentView as? NSCollectionView)
    for sections in [groups, Array(groups.reversed())] {
        list.update(sections, session: session, reset: true)
        list.layoutSubtreeIfNeeded()
        for index in sections.indices {
            let path = IndexPath(item: 2, section: index)
            let frame = try #require(collection.collectionViewLayout?.layoutAttributesForItem(at: path)?.frame)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: frame.minY))
            scroll.reflectScrolledClipView(scroll.contentView)
            list.layoutSubtreeIfNeeded()
            #expect(landed.last == sections[index].id)
            let callbacks = landed.count
            for offset in 1...20 {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: frame.minY + CGFloat(offset)))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            #expect(landed.count == callbacks)
        }
    }
}

@MainActor
@Test func akSongsScrolledSelectionFollowsProfileAndTextSizeReflow() throws {
    let list = AKSongsList(identifier: "fst.songs.list")
    let controller = NSViewController()
    controller.view = list
    let window = akJourneyWindow(controller, size: CGSize(width: 920, height: 410))
    defer { window.close() }
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let entries = (0..<60).map { akSongsEntry("song-\($0)") }
    list.update([AKSongsGroup(id: "", title: "", entries: entries)], session: session)
    list.layoutSubtreeIfNeeded()
    let scroll = list.scrollView
    let collection = try #require(scroll.documentView as? NSCollectionView)
    let layout = try #require(collection.collectionViewLayout)
    func frame(_ index: Int) throws -> NSRect {
        let path = IndexPath(item: index, section: 0)
        return try #require(layout.layoutAttributesForItem(at: path)).frame
    }
    let anchor = try frame(20)
    try #require(try frame(21).minY == anchor.minY)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: anchor.minY + 11))
    scroll.reflectScrolledClipView(scroll.contentView)
    list.selectedIndex = 21
    list.focus()
    var opened: [String] = []
    list.onActivate = { opened.append($0) }
    for (profile, scale) in [(true, CGFloat(1)), (true, 1.75), (false, 1.75), (false, 1)] {
        list.profileSelected = profile
        list.textScale = scale
        list.layoutSubtreeIfNeeded()
        let first = try frame(20), second = try frame(21)
        #expect(abs(first.minY - scroll.contentView.bounds.minY + 11) <= 1)
        #expect((first.minY == second.minY) == (!profile && scale == 1))
        #expect(window.firstResponder === collection && list.selectedIndex == 21)
        let selected = try #require(collection.item(at: IndexPath(item: 21, section: 0))?.view)
        #expect(selected.isAccessibilitySelected() && selected.accessibilityIdentifier() == entries[21].identifier)
        #expect(selected.accessibilityLabel() == entries[21].accessibility)
        #expect(opened.isEmpty)
    }
    list.activateSelection()
    #expect(opened == ["song-21"])
}

@MainActor
@Test(arguments: [640, 900])
func akSongsArrowsFollowTheDisplayedColumnsAndSectionBoundaries(width: Int) throws {
    let list = AKSongsList(identifier: "fst.songs.list")
    let controller = NSViewController()
    controller.view = list
    let window = akJourneyWindow(controller, size: CGSize(width: width, height: 450))
    defer { window.close() }
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let groups = ["A", "B"].map { id in
        AKSongsGroup(id: id, title: id, entries: (0..<5).map { akSongsEntry("\(id)\($0)") })
    }
    let collection = try #require(list.scrollView.documentView as? NSCollectionView)
    func arrow(down: Bool) throws {
        let code = down ? NSDownArrowFunctionKey : NSUpArrowFunctionKey
        let text = String(try #require(UnicodeScalar(UInt16(code))))
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: text,
            charactersIgnoringModifiers: text, isARepeat: false, keyCode: down ? 125 : 126))
        window.sendEvent(event)
    }
    for grid in [false, true] {
        list.update(groups, session: session, grid: grid, reset: true)
        list.layoutSubtreeIfNeeded()
        try #require(window.makeFirstResponder(collection))
        try arrow(down: true)
        #expect(list.selectedIndex == 0)
        let columns = grid ? (width == 900 ? 3 : 2) : (width == 900 ? 2 : 1)
        try arrow(down: true)
        #expect(list.selectedIndex == columns)
        try arrow(down: false)
        #expect(list.selectedIndex == 0)
        list.selectedIndex = 4
        try arrow(down: true)
        #expect(list.selectedIndex == 5 + 4 % columns)
        try arrow(down: false)
        #expect(list.selectedIndex == 4)
    }
}

@MainActor
@Test func akSongsQuickLinksReflectReverseScrollAndMenuLanding() async throws {
    let session = try await akJourneySession()
    let page = AKSongsViewController(context: AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil))
    let window = akJourneyWindow(page, size: CGSize(width: 640, height: 480))
    defer { window.close() }
    let list = try #require(page.primaryList as? AKSongsList)
    try await akJourneyAwait { list.selectionCount > 0 && session.currentShop != nil }
    let groups = ["A", "B", "C"].map { id in
        AKSongsGroup(id: id, title: id, entries: (0..<15).map { akSongsEntry("\(id)\($0)") })
    }
    list.update(groups, session: session, reset: true)
    page.view.layoutSubtreeIfNeeded()
    let links = try #require(page.quickLinks)
    let scroll = list.scrollView
    let collection = try #require(scroll.documentView as? NSCollectionView)
    let menu = NSMenu(title: "Quick Links")
    for section in [0, 1, 0] {
        let path = IndexPath(item: 2, section: section)
        let frame = try #require(collection.collectionViewLayout?.layoutAttributesForItem(at: path)?.frame)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: frame.minY))
        scroll.reflectScrolledClipView(scroll.contentView)
        AKMainMenu.populateQuickLinks(menu, links: links, target: page, action: #selector(AKPageController.chooseQuickLink(_:)))
        #expect(menu.items.filter { $0.state == .on }.map(\.title) == [groups[section].title])
    }
    #expect(links.currentFrame(for: "B") == nil)
    menu.performActionForItem(at: 2)
    try await akJourneyAwait { links.activeID == "C" && list.copyText == "C0" }
    #expect(links.isLanded("C"))
    scroll.contentView.scroll(to: .zero)
    scroll.reflectScrolledClipView(scroll.contentView)
    #expect(links.activeID == "A")
}

@MainActor
@Test func akSongsSortAndFilterApplyImmediatelyAndExposeNativeAX() async throws {
    var choice: (SongSortMode, Bool) = (.title, true)
    let sort = AKSongsSortController(mode: .title, ascending: true, modes: [.title, .artist], instrumentModes: [],
                                     shopAvailable: false, identifier: "fst.songs.sort") { choice = ($0, $1) }
    let sortWindow = akJourneyWindow(sort, size: CGSize(width: 340, height: 470))
    defer { sortWindow.close() }
    let artist = try #require(akSongsButton(sort.view, "fst.songs.sort.mode.artist"))
    artist.performClick(nil)
    #expect(choice.0 == .artist && choice.1)
    let descending = try #require(akSongsButton(sort.view, "fst.songs.sort.direction.descending"))
    descending.performClick(nil)
    #expect(choice.0 == .artist && !choice.1)
    #expect(akSongsButton(sort.view, "fst.songs.sort.direction.descending")?.isAccessibilitySelected() == true)
    #expect(akJourneyNamedControls(akJourneyAX(sort.view)).isEmpty)

    var general = SongGeneralFilter()
    var player = SongPlayerScoreFilter()
    let filter = AKSongsFilterController(general: general, player: player, instrument: nil, visible: [.lead],
        songs: [], showShop: true, shopAvailable: true, selectedPlayer: true, scoreAvailable: true, invalid: true,
        seasons: [0]) { general = $0; player = $1; _ = $2 }
    let filterWindow = akJourneyWindow(filter, size: CGSize(width: 560, height: 640))
    defer { filterWindow.close() }
    let score = try #require(akSongsButton(filter.view, "fst.songs.filter.score-sections"))
    score.performClick(nil)
    try await akJourneyAwait { score.nextKeyView?.accessibilityIdentifier().hasPrefix("fst.songs.filter.score.global.") == true }
    let global = try #require(akSongsButton(filter.view, "fst.songs.filter.score.global.hasFCs"))
    global.performClick(nil)
    #expect(player.contains(.hasFCs, for: .lead))
    let shop = try #require(akSongsButton(filter.view, "fst.songs.filter.shop"))
    shop.performClick(nil)
    try await akJourneyAwait { shop.nextKeyView?.accessibilityIdentifier() == "fst.songs.filter.shop-available" }
    let unavailable = try #require(akSongsButton(filter.view, "fst.songs.filter.shop-unavailable"))
    unavailable.performClick(nil)
    #expect(general.shop.available && !general.shop.unavailable)
    let reset = try #require(akSongsButton(filter.view, "fst.songs.filter.reset"))
    reset.performClick(nil)
    #expect(general == SongGeneralFilter() && player == SongPlayerScoreFilter())
    #expect(akJourneyNamedControls(akJourneyAX(filter.view)).isEmpty)
}

@MainActor
@Test func akSongsAndShopRoutesHostFixtureCatalogueAndOfficialOffers() async throws {
    let session = try await akJourneySession()
    let model = MacAppModel(session: session, storage: nil)
    for section in [FestivalSection.songs, .shop] {
        let context = AKContext(model: model, navigator: nil, section: section)
        let controller = try #require(AKSongsRoutes.root(for: section, context: context))
        let window = akJourneyWindow(controller)
        defer { window.close() }
        try await akJourneyAwait { akJourneyAX(controller.view).contains { $0.name.contains("Fixture Pulse") } }
        let nodes = akJourneyAX(controller.view)
        #expect(nodes.contains { $0.id == (section == .songs ? "fst.songs.search" : "fst.shop.list") })
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }
}

@MainActor
@Test func akShopFilterIncludesEveryGroupAndResetsToTheDefault() throws {
    var saved = ShopOfferFilter()
    let controller = AKShopFilterController(filter: saved) { saved = $0 }
    let window = akJourneyWindow(controller, size: CGSize(width: 420, height: 360))
    defer { window.close() }
    let new = try #require(akSongsButton(controller.view, "fst.shop.filter.new"))
    new.performClick(nil)
    #expect(!saved.new && saved.available && saved.leavingTomorrow)
    let reset = try #require(akSongsButton(controller.view, "fst.shop.filter.reset"))
    reset.performClick(nil)
    #expect(saved == ShopOfferFilter())
    #expect(akJourneyNamedControls(akJourneyAX(controller.view)).isEmpty)
}
#endif
