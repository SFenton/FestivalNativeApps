#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

@MainActor
@Suite(.serialized)
struct ShopFilterRenderTests {
    private func offers() throws -> [ShopSong] {
        let data = Data(#"""
        {"count":2,"songs":[
          {"songId":"new","title":"New","artist":"Fixture","shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/new","leavingTomorrow":false,"isNew":true},
          {"songId":"leaving","title":"Leaving","artist":"Fixture","shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/leaving","leavingTomorrow":true,"isNew":false}]}
        """#.utf8)
        let response = try JSONDecoder().decode(ShopResponse.self, from: data)
        try response.validate()
        return response.songs
    }

    @Test func shopFilterDefaultShowsEveryOffer() throws {
        #expect(ShopOfferFilter().filtered(try offers()).map(\.id) == ["new", "leaving"])
    }

    @Test func shopFilterHidesSwitchedOffAvailability() throws {
        let offers = try offers()
        #expect(ShopOfferFilter(leavingTomorrow: false).filtered(offers).map(\.id) == ["new"])
        #expect(ShopOfferFilter(new: false).filtered(offers).map(\.id) == ["leaving"])
    }

    @Test func shopFilterMigratesSavedShowOnlySwitches() throws {
        let offers = try offers()
        #expect(ShopOfferFilter.decodeSaved("", legacyNew: true).filtered(offers).map(\.id) == ["new"])
        #expect(ShopOfferFilter.decodeSaved("", legacyNew: false, legacyAvailable: false,
                                           legacyLeavingTomorrow: false).filtered(offers).count == 2)
    }

    @Test func shopFilterWithNoMatchesShowsNamedNativeEmptyState() throws {
        #expect(ShopOfferFilter(new: false, leavingTomorrow: false).filtered(try offers()).isEmpty)
        let empty = AKStateView(.empty(ShopEmptyCopy.filteredTitle, ShopEmptyCopy.filteredSubtitle))
        let controller = NSViewController()
        controller.view = empty
        let window = akJourneyWindow(controller)
        defer { window.close() }
        #expect(empty.accessibilityLabel() == "\(ShopEmptyCopy.filteredTitle). \(ShopEmptyCopy.filteredSubtitle)")
        #expect(akJourneyAX(empty).filter { $0.id == "fst.status" && $0.role == "AXStaticText" }.map(\.name) ==
                ["\(ShopEmptyCopy.filteredTitle). \(ShopEmptyCopy.filteredSubtitle)"])
        #expect(empty.subviews.first?.subviews.compactMap { $0 as? NSTextField }.contains {
            $0.stringValue == ShopEmptyCopy.filteredSubtitle
        } == true)
        #expect(empty.subviews.first?.subviews.compactMap { $0 as? NSButton }.allSatisfy(\.isHidden) == true)
        let pixels = try shopStatusPixels(nativeHostedImage(empty))
        #expect(pixels.gold == 0 && pixels.red == 0)
    }

    @Test func shopFilterButtonAccessibilityValue() {
        #expect(ShopScreen.filterAccessibilityValue(ShopOfferFilter()) == "No filters")
        #expect(ShopScreen.filterAccessibilityValue(ShopOfferFilter(new: false, leavingTomorrow: false)) ==
                "Hiding New, Leaving Tomorrow")
        #expect(ShopScreen.filterAccessibilityValue(ShopOfferFilter(new: false, available: false, leavingTomorrow: false)) ==
                "Hiding New, Available, Leaving Tomorrow")
        #expect(ShopAvailability.allCases.allSatisfy { !ShopFilterSheet.hint($0).isEmpty })
    }
}
#endif
