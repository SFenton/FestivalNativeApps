#if os(macOS)
import AppKit
import Testing
@testable import FestivalCore
@testable import FestivalUI

@MainActor
@Suite(.serialized)
struct SongsScrollAwayAccessibilityTests {
    @Test func nativeSongsSectionsSelectTheLandedRowAndIgnoreUnknownJumps() throws {
        let list = AKSongsList(identifier: "fst.songs.list")
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let groups = ["A", "B", "C"].map { label in
            AKSongsGroup(id: label, title: label, entries: [
                AKSongsEntry(id: label, title: "\(label) Song", subtitle: "Fixture", detail: nil,
                             artwork: nil, highlight: nil, showsShopMembership: false, action: nil, actionID: nil,
                             identifier: "fst.songs.row.\(label)", accessibility: "\(label) Song, Fixture")
            ])
        }
        list.update(groups, session: session)
        let controller = NSViewController()
        controller.view = list
        let window = akJourneyWindow(controller, size: CGSize(width: 700, height: 500))
        defer { window.close() }
        var landed: [String] = []
        list.onSection = { landed.append($0) }
        list.jump(to: "missing")
        #expect(landed.isEmpty && list.selectedIndex == nil)
        list.jump(to: "B")
        #expect(landed == ["B"] && list.selectedIndex == 1 && list.copyText == "B Song")
        list.jump(to: "C")
        #expect(landed == ["B", "C"] && list.selectedIndex == 2 && list.copyText == "C Song")
        list.jump(to: "A")
        #expect(landed == ["B", "C", "A"] && list.selectedIndex == 0)
        let nodes = akJourneyAX(list)
        #expect(nodes.contains { $0.id == "fst.songs.row.A" && $0.role == "AXButton" && $0.name.contains("A Song") })
    }
}
#endif
