#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Native Shop sort and persistence

@MainActor
@Test(arguments: [false, true])
func shopSortOrdersListAndGrid(grid: Bool) async throws {
    let suite = "fst.shop-sort.\(UUID())"
    let storage = try #require(UserDefaults(suiteName: suite))
    defer { storage.removePersistentDomain(forName: suite) }
    let preferences = PagePreferenceStore(defaults: storage)
    preferences.set(PagePreferences.shopViewMode, grid ? "grid" : "list")
    let navigator = AKStateNavigator()
    let session = try await akJourneySession()
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: .shop)
    navigator.context = context
    for restored in [false, true] {
        let shop = AKShopViewController(context: context, preferences: preferences)
        let window = akJourneyWindow(shop, size: CGSize(width: grid ? 820 : 402, height: 620))
        defer { window.close() }
        try await akJourneyAwait { shop.primaryList?.selectionCount == 2 }
        let collection = try #require(shop.activeScrollView?.documentView as? NSCollectionView)
        func checkOrder(ascending: Bool) throws {
            shop.view.layoutSubtreeIfNeeded()
            let first = try #require(collection.item(at: IndexPath(item: 0, section: 0))?.view)
            let second = try #require(collection.item(at: IndexPath(item: 1, section: 0))?.view)
            let orbit = ascending ? first : second
            let pulse = ascending ? second : first
            #expect(orbit.accessibilityLabel()?.contains("Leaving Tomorrow") == true)
            #expect(pulse.accessibilityLabel()?.contains("New") == true)
            #expect(grid ? first.frame.maxX <= second.frame.minX : first.frame.maxY <= second.frame.minY)
            for (view, gold) in [(orbit, false), (pulse, true)] {
                let border = try #require(view.layer?.borderColor)
                let color = try #require(NSColor(cgColor: border)?.usingColorSpace(.sRGB))
                let matches = gold ? shopNewGold : shopLeavingRed
                #expect(matches(color.redComponent, color.greenComponent, color.blueComponent))
            }
        }
        try checkOrder(ascending: !restored)
        let sort = try #require(shop.pageMenus.page?.sort)
        sort()
        let popover = try #require(navigator.popover as? AKSongsSortController)
        let tools = akJourneyWindow(popover, size: CGSize(width: 340, height: 470))
        defer { tools.close() }
        func button(_ suffix: String) throws -> NSButton {
            try #require(qzNativeControl("fst.shop.sort.\(suffix)", in: popover.view) as? NSButton)
        }
        if restored {
            #expect(try button("direction.descending").isAccessibilitySelected())
            try button("reset").performClick(nil)
            #expect(preferences.value(PagePreferences.shopSort).isDefault)
            try checkOrder(ascending: true)
        } else {
            let modes = akJourneyAX(popover.view).filter { $0.id.hasPrefix("fst.shop.sort.mode.") }
            #expect(modes.map(\.id) == ["title", "artist", "year", "duration"].map { "fst.shop.sort.mode.\($0)" })
            let before = try nativeHostedImage(popover.view)
            for mode in [SongSortMode.artist, .year, .duration] {
                try button("mode.\(mode.rawValue)").performClick(nil)
                #expect(preferences.value(PagePreferences.shopSort).mode == mode)
            }
            try button("direction.descending").performClick(nil)
            let after = try nativeHostedImage(popover.view)
            #expect(nativeHostedControlPixels(after).bright > 20)
            #expect(nativeHostedSignature(before) != nativeHostedSignature(after))
            try button("mode.title").performClick(nil)
            #expect(preferences.value(PagePreferences.shopSort) == ShopSortChoice(mode: .title, ascending: false))
            #expect(storage.object(forKey: PagePreferences.songsSortModeKey) == nil)
            try checkOrder(ascending: false)
        }
    }
}

/// The Sort button names the paused Duration fallback.
@Test func shopSortChoiceDescribesPausedDuration() {
    let paused = ShopSortChoice(mode: .duration, ascending: false)
    #expect(paused.accessibilityValue(paused: true) == "Duration, descending, paused; showing Title order")
    #expect(!ShopScreen.sortPausedMessage.isEmpty)
}
#endif
