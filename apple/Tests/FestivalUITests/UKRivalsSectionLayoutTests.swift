#if DEBUG && os(iOS)
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit Rivals sections")
struct UKRivalsSectionLayoutTests {
    @Test("The hub keeps Song, Instrument and Leaderboard order")
    func sectionOrderAndQuickLinksStayAligned() {
        let sections = UKRivalsHubSection.allCases
        let plan = UKRivalsHubSectionPlan(
            song: [String](),
            instrument: ["Lead"],
            leaderboard: ["Lead"]
        )

        #expect(sections.map(\.title) == [
            "Song Rivals", "Instrument Rivals", "Leaderboard Rivals",
        ])
        #expect(sections.map(\.identifier) == [
            "song-rivals", "instrument-rivals", "leaderboard-rivals",
        ])
        #expect(plan.values(for: .song).isEmpty)
        #expect(plan.values(for: .instrument) == ["Lead"])
        #expect(plan.values(for: .leaderboard) == ["Lead"])
    }

    @Test("A reusable pinned heading is one accessible header")
    func pinnedHeaderOwnsOneHeadingElement() {
        let header = UKPinnedSectionHeaderView()
        header.configure(
            title: "Instrument Rivals",
            identifier: "fst.rivals.section.instrument-rivals",
            hingeProvider: { nil }
        )
        header.frame = CGRect(x: 0, y: 0, width: 360, height: 40)
        header.layoutIfNeeded()

        #expect(header.isAccessibilityElement)
        #expect(header.accessibilityTraits.contains(.header))
        #expect(header.accessibilityLabel == "Instrument Rivals")
        #expect(
            header.accessibilityIdentifier
                == "fst.rivals.section.instrument-rivals"
        )
    }
}
#endif
