import CoreGraphics
import Testing
@testable import FestivalUI

// MARK: - Shared empty state copy (issue #377)

@Test func combinedEmptyStateReadsTitleThenSubtitle() {
    #expect(FestivalEmptyStateCopy.accessibilityLabel(title: "No Songs Found", subtitle: "Try again.")
            == "No Songs Found. Try again.")
    #expect(FestivalEmptyStateCopy.accessibilityLabel(title: "No Songs Found", subtitle: nil)
            == "No Songs Found")
    #expect(FestivalEmptyStateCopy.accessibilityLabel(title: "No Songs Found", subtitle: "")
            == "No Songs Found")
}

/// The Item Shop's empty states use the web's EmptyState copy (issue #377): the web Shop
/// has no filters, so the filtered state borrows the web's filtered-empty wording, and
/// neither offers a Reset.
@Test func shopEmptyCopyFollowsWeb() {
    #expect(ShopEmptyCopy.emptyTitle == "No songs in the Item Shop")
    #expect(ShopEmptyCopy.emptySubtitle == "Check back later \u{2014} the shop updates regularly.")
    #expect(ShopEmptyCopy.filteredTitle == "No Item Shop songs match your filters")
    #expect(ShopEmptyCopy.filteredSubtitle.hasPrefix("Try changing your filters"))
    for copy in [ShopEmptyCopy.filteredTitle, ShopEmptyCopy.filteredSubtitle] {
        #expect(!copy.localizedCaseInsensitiveContains("reset"))
        #expect(!copy.localizedCaseInsensitiveContains("offers"))
    }
}

#if os(macOS)
import AppKit

// MARK: - Hosted placement


#endif
