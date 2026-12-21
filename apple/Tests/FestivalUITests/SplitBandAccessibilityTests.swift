#if os(macOS)
import AppKit
import Testing
@testable import FestivalAppSupport
@testable import FestivalUI

/// Checks the native split without treating the fixed gap as a draggable splitter.
@MainActor
@Suite(.serialized)
struct SplitBandAccessibilityTests {
    @Test(arguments: [false, true])
    func contrastOnlyDrawsAMidpointHairline(increased: Bool) throws {
        let frame = CGRect(x: 0, y: 0, width: 801, height: 600)
        for hinge in [nil, CGRect(x: 395, y: 0, width: 11, height: 600)] {
            let geometry = try #require(OnDemandSplitPolicy.geometry(.init(
                container: frame, isLandscape: true, isRegular: true, hinge: hinge
            )))
            #expect(OnDemandSplitPolicy.drawsDividerLine(geometry, increasedContrast: increased)
                    == (increased && hinge == nil))
        }
    }

    @Test func nativePaneOrderAndDividerAccessibility() async throws {
        let model = MacAppModel(session: try await akJourneySession(player: true), storage: nil)
        let stack = AKSectionStack(section: .rivals, context: AKContext(model: model, navigator: nil, section: .rivals))
        let window = akJourneyWindow(stack, size: CGSize(width: 960, height: 640))
        defer { window.close() }
        model.navigation.paths[.rivals] = [.rivalDetail(rivalId: "fixture-player-2", name: "Fixture Player 2", scope: nil)]
        stack.apply(width: 960)
        stack.view.layoutSubtreeIfNeeded()
        try await akJourneyAwait { akJourneyAX(stack.view).contains { $0.id == "fst.rivals.list" } }
        let nodes = akJourneyAX(stack.view)
        let list = try #require(nodes.firstIndex { $0.id == "fst.rivals.list" })
        let detail = try #require(nodes.firstIndex { $0.id == "fst.split.trailing" })
        #expect(list < detail)
        #expect(nodes[detail].name == "Detail")
        #expect(!nodes.contains { $0.role == "AXSplitter" || $0.id == "fst.split.divider" })
    }
}
#endif
