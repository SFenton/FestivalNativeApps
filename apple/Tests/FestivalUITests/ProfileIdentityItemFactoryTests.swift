#if os(iOS)
import FestivalCore
import Testing
import UIKit
@testable import FestivalUI

// MARK: - Profile identity items

@MainActor
struct ProfileIdentityItemFactoryTests {
    @Test func horizontalSelectUsesTheSharedTitleAndPendingIdentifier() {
        let item = ProfileIdentityItemFactory.make(
            action: .select,
            enabled: false,
            chrome: .tabBar
        ) {}

        #expect(item.title == FestivalControlNames.select)
        #expect(item.accessibilityLabel == ProfileIdentityAction.select.title)
        #expect(item.accessibilityIdentifier == "fst.player.select.pending")
        #expect(!item.isEnabled)
        #expect(item.accessibilityTraits.contains(.button))
    }

    @Test func horizontalSwitchUsesProductionStylingAndAction() {
        var performed = false
        let item = ProfileIdentityItemFactory.make(
            action: .switchTo,
            enabled: true,
            chrome: .sidebar
        ) {
            performed = true
        }

        #expect(item.title == FestivalControlNames.switchProfile)
        #expect(item.accessibilityIdentifier == "fst.player.select")
        #expect(item.isEnabled)
        if #available(iOS 26.0, *) {
            #expect(item.style == .prominent)
        } else {
            #expect(item.style == .done)
        }
        item.primaryAction?.performWithSender(nil, target: nil)
        #expect(performed)
    }

    @Test func railSelectUsesTheRealSymbolPriorityAndIdentifier() {
        let item = ProfileIdentityItemFactory.make(
            action: .select,
            enabled: true,
            chrome: .verticalBar(.trailing)
        ) {}

        #expect(item.image != nil)
        #expect(item.image?.isEqual(UIImage(systemName: ProfileIdentityAction.select.systemImage)) == true)
        #expect(item.accessibilityLabel == ProfileIdentityAction.select.title)
        #expect(item.accessibilityIdentifier == "fst.player.select.rail")
        #expect(item.accessibilityTraits.contains(.button))
        if #available(iOS 27.0, *) {
            #expect(item.visibilityPriority == .high)
        }
    }
}
#endif
