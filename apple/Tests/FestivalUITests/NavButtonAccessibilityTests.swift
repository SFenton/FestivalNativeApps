#if os(iOS)
import FestivalCore
import Testing
import UIKit
@testable import FestivalUI

@MainActor
private final class SlabHeaderChromeActions: UKChromeActions {
    let chromeSession = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let chromeLayout = DeviceLayout.standardPhone
    let chromeFloatsPageTools = true
    let chromeIsSlabPhone = true

    func chromeOpenDrawer() {}
    func chromeOpenNotifications() {}
    func chromePressProfile() {}
}

@MainActor
@Suite("Slab iPhone header accessibility")
struct SlabPhoneNavButtonAccessibilityTests {
    @Test("Header tools read before Profile")
    func slabPhoneHeaderToolsReadBeforeProfile() throws {
        let controller = UIViewController()
        func item(_ identifier: String, _ label: String) -> UIBarButtonItem {
            let item = UIBarButtonItem(
                title: label, image: UIImage(systemName: "line.3.horizontal.decrease"), menu: UIMenu(children: [])
            )
            item.accessibilityIdentifier = identifier
            item.accessibilityLabel = label
            return item
        }
        let tool = item("fst.suggestions.filter-button", "Filter")
        let quick = item("fst.quick-links.open", "Quick Links")

        UKRootChrome.install(
            on: controller, actions: SlabHeaderChromeActions(), drawer: false,
            pageItems: [tool, quick], showsNotifications: false
        )

        let ordered = Array(
            (try #require(controller.navigationItem.rightBarButtonItems)).reversed()
        )
        #expect(ordered.map(\.accessibilityIdentifier) == [
            "fst.suggestions.filter-button", "fst.quick-links.open", nil, "fst.shell.profile",
        ])
        #expect(ordered.dropLast().compactMap(\.accessibilityLabel) == ["Filter", "Quick Links"])
        #expect(PageToolsRowPolicy.destination(
            floatsAboveTabBar: true, verticalBar: false, staysInBar: false,
            prefersBottomRail: false, slabPhone: true
        ) == .floatingRow)
    }
}
#endif
