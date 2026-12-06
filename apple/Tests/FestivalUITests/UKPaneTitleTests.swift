#if DEBUG && os(iOS)
import FestivalCore
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit pane title geometry")
struct UKPaneTitleTests {
    @Test("Pane title centers on the visible span with one accessible heading")
    func centersOnVisibleSpan() throws {
        let title = UKPaneTitleView(
            instrument: .bass, title: "Bass Rankings",
            identifier: "fst.full-rankings.pane-title"
        )
        title.frame = CGRect(x: 0, y: 0, width: 600, height: 44)
        title.visibleSpanProvider = { _ in
            CGRect(x: 0, y: 0, width: 520, height: 44)
        }
        title.layoutIfNeeded()

        #expect(abs(title.debugContentFrame.midX - 260) <= 1)
        #expect(title.isAccessibilityElement)
        #expect(title.accessibilityTraits.contains(.header))
        #expect(title.accessibilityLabel == "Bass Rankings")
        #expect(title.accessibilityIdentifier == "fst.full-rankings.pane-title")
        #expect(title.debugContentFrame.width <= 260)
    }

    @Test("Pane title clamps beside a reserved leading item")
    func clampsBesideLeadingBarItems() {
        let title = UKPaneTitleView(
            instrument: nil, title: "Leaderboards",
            identifier: "fst.leaderboards.pane-title"
        )
        title.frame = CGRect(x: 200, y: 0, width: 400, height: 44)
        title.visibleSpanProvider = { _ in
            CGRect(x: -200, y: 0, width: 400, height: 44)
        }
        title.layoutIfNeeded()

        #expect(title.debugContentFrame.minX >= -0.5)
        #expect(abs(title.debugContentFrame.midX - title.debugContentFrame.width / 2) <= 1)
    }
}
#endif
