#if os(iOS)
import Testing
import UIKit
@testable import FestivalUI

@Suite("UIKit page safe-area policy")
struct UKPageSafeAreaPolicyTests {
    @Test("A right-edge divider cancels only the window rail")
    func dividerAtRight() {
        let correction = UKPageSafeAreaPolicy.correction(
            isSideBySide: true,
            dividerAtRight: true,
            windowInsets: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 71),
            observed: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 71),
            current: .zero,
            pane: .zero
        )

        #expect(correction.left == 0)
        #expect(correction.right == -71)
    }

    @Test("A full-width stack clears stale horizontal corrections")
    func notSideBySide() {
        let correction = UKPageSafeAreaPolicy.correction(
            isSideBySide: false,
            dividerAtRight: true,
            windowInsets: UIEdgeInsets(top: 0, left: 71, bottom: 0, right: 84),
            observed: .zero,
            current: UIEdgeInsets(top: 0, left: -71, bottom: 0, right: -84),
            pane: .zero
        )

        #expect(correction.left == 0)
        #expect(correction.right == 0)
    }

    @Test("A left-edge divider mirrors the correction")
    func dividerAtLeft() {
        let correction = UKPageSafeAreaPolicy.correction(
            isSideBySide: true,
            dividerAtRight: false,
            windowInsets: UIEdgeInsets(top: 0, left: 71, bottom: 0, right: 0),
            observed: UIEdgeInsets(top: 0, left: 71, bottom: 0, right: 0),
            current: .zero,
            pane: .zero
        )

        #expect(correction.left == -71)
        #expect(correction.right == 0)
    }
}
#endif
