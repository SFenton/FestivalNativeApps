import Testing
import FestivalCore
@testable import FestivalUI

/// The words on a hub rival row, shared by the SwiftUI row and the UIKit port.
@Suite("Rival row copy")
struct RivalRowCopyTests {
    @Test("The ahead pill shows behindCount and the behind pill aheadCount (web RivalRow pairing)")
    func pillsAreCrossed() {
        let copy = RivalRowCopy(name: "Rival", behindCount: 12, aheadCount: 3)
        #expect(copy.aheadPill == "12 Ahead")
        #expect(copy.behindPill == "3 Behind")
    }

    @Test("The spoken label names the rival and both counts")
    func spokenLabel() {
        let copy = RivalRowCopy(name: "Rival", behindCount: 12, aheadCount: 3)
        #expect(copy.accessibilityLabel == "Rival, 12 songs ahead, 3 songs behind")
    }

    @Test("A rival without a name reads Unknown Player")
    func unknownPlayer() {
        #expect(RivalRowCopy(name: nil, behindCount: 0, aheadCount: 0).name == "Unknown Player")
    }

    @Test("All Rivals groups Ahead before Behind and omits empty buckets")
    func allRivalsBuckets() {
        struct Row: Hashable {
            let id: String
            let direction: RivalDirection
        }

        let mixed = [
            Row(id: "below", direction: .below),
            Row(id: "above-1", direction: .above),
            Row(id: "above-2", direction: .above),
        ]
        let buckets = AllRivalsBucket.group(mixed, direction: \.direction)

        #expect(buckets.map(\.id) == ["ahead", "behind"])
        #expect(buckets.map(\.rows.count) == [2, 1])
        #expect(AllRivalsBucket.group([mixed[0]], direction: \.direction).map(\.id) == ["behind"])
        #expect(AllRivalsBucket.group([Row](), direction: \.direction).isEmpty)
        #expect(buckets.compactMap(\.section.quickLink.icon) == [
            .system("arrow.up"), .system("arrow.down"),
        ])
        #expect(AllRivalsBucket.quickLinks(buckets).map(\.id) == ["ahead", "behind"])
        #expect(AllRivalsBucket.quickLinks(Array(buckets.prefix(1))).isEmpty)
    }

    @Test("Rivalry section titles resolve without the main actor")
    func rivalryTitle() {
        #expect(RivalryScreen.title(for: "closest_battles") == "Closest Battles")
        #expect(RivalryScreen.title(for: "nope") == "Rivalry")
    }
}
