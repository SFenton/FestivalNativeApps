#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - All Rivals parity

@MainActor
@Suite(.serialized)
struct AKAllRivalsParityTests {
    private let golf = "f1c749eb07c32578cfa3e59ec38c03a8"
    private let bravo = "f1c71052e0052ae7143f3b3c750f2f49"

    /// Mounts a real All Rivals page with a selected fixture account and loopback service.
    /// - Parameters:
    ///   - scope: The originating rival scope.
    ///   - navigator: Receiver for row actions.
    /// - Returns: The mounted page and its retained window.
    private func mount(_ scope: RivalScope, navigator: AKStateNavigator) async throws -> (AKAllRivalsController, NSWindow) {
        let origin = try await RivalsMockService.shared.baseURL()
        let session = try akJourneySession(origin: origin, account: ("fixture-riv", "Fixture Viewer"))
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: .rivals)
        navigator.context = context
        let page = AKAllRivalsController(context: context, scope: scope)
        let window = akJourneyWindow(page, size: CGSize(width: 800, height: 1600))
        try await akJourneyAwait { page.selectionCount > 0 }
        return (page, window)
    }

    @Test func leadReachableOrderUsesContractIDsAndDirections() async throws {
        let navigator = AKStateNavigator()
        let (page, window) = try await mount(.song(instruments: ["Solo_Guitar"]), navigator: navigator)
        defer { window.close() }
        let nodes = akJourneyReachableAX(page.view).filter { $0.role == "AXHeading" || $0.role == "AXButton" }
        let expected: [(String, String, String)] = [
            ("fst.all-rivals.title", "AXHeading", "Lead Rivals"),
            ("fst.all-rivals.section.ahead", "AXHeading", "Ahead"),
            ("fst.all-rivals.row.\(golf)", "AXButton", "Fixture Rival Golf, 128 songs ahead, 243 songs behind"),
            ("fst.all-rivals.row.f1c7f9da2f4c13b52437fac7ae3f9120", "AXButton", "Fixture Rival Echo, 38 songs ahead, 385 songs behind"),
            ("fst.all-rivals.row.f1c74606d0c9692c3273311486f53945", "AXButton", "Fixture Rival Alpha, 169 songs ahead, 244 songs behind"),
            ("fst.all-rivals.section.behind", "AXHeading", "Behind"),
            ("fst.all-rivals.row.f1c725ca7ae938ccd4c504e849839509", "AXButton", "Fixture Rival Charlie, 359 songs ahead, 101 songs behind"),
            ("fst.all-rivals.row.\(bravo)", "AXButton", "Fixture Rival Bravo, 448 songs ahead, 86 songs behind"),
            ("fst.all-rivals.row.f1c7982fe2046cb408d1d5e922dbf13e", "AXButton", "Fixture Rival Foxtrot, 173 songs ahead, 147 songs behind"),
        ]
        let relevant = nodes.filter { node in expected.contains { $0.2 == node.name } }
        #expect(relevant.map(\.name) == expected.map(\.2))
        for (id, role, name) in expected {
            let matches = nodes.filter { $0.name == name }
            #expect(matches.count == 1, "Expected exactly one reachable \(name)")
            #expect(matches.first?.id == id, "\(name) must use \(id)")
            #expect(matches.first?.role == role, "\(name) must expose \(role)")
        }
    }

    @Test(arguments: [
        (RivalScope.song(instruments: ["Solo_Guitar"]), "Fixture Rival Golf", "f1c749eb07c32578cfa3e59ec38c03a8"),
        (RivalScope.song(instruments: ["Solo_Guitar", "Solo_Bass"]), "Fixture Rival Golf", "f1c749eb07c32578cfa3e59ec38c03a8"),
        (RivalScope.combo(token: "03", instruments: ["Solo_Guitar", "Solo_Bass"]), "Fixture Rival Golf", "f1c749eb07c32578cfa3e59ec38c03a8"),
        (RivalScope.leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore), "Fixture Rival Bravo", "f1c71052e0052ae7143f3b3c750f2f49"),
    ])
    func rowPressPreservesScope(scope: RivalScope, name: String, account: String) async throws {
        let navigator = AKStateNavigator()
        let (page, window) = try await mount(scope, navigator: navigator)
        defer { window.close() }
        let row = try #require(page.rivalRow(account: account, scope: scope))
        let cell = try #require(page.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? AKRivalsCell)
        #expect(cell.accessibilityRole() == .button)
        #expect(cell.accessibilityLabel()?.hasPrefix(name) == true)
        #expect(cell.accessibilityPerformPress())
        #expect(navigator.details == [.rivalDetail(rivalId: account, name: name, scope: scope)])
    }

    @Test func quickLinksUseDirectionGlyphsAndHideForOneBucket() async throws {
        let navigator = AKStateNavigator()
        let (page, window) = try await mount(.song(instruments: ["Solo_Guitar"]), navigator: navigator)
        defer { window.close() }
        #expect(page.links.isAvailable)
        #expect(page.links.sections.map(\.id) == ["ahead", "behind"])
        #expect(page.links.sections.map(\.title) == ["Ahead", "Behind"])
        #expect(page.links.sections.map(\.icon) == [.system("arrow.up"), .system("arrow.down")])

        let singleNavigator = AKStateNavigator()
        let (single, singleWindow) = try await mount(.leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore),
                                                     navigator: singleNavigator)
        defer { singleWindow.close() }
        #expect(single.groupRows.map(\.id) == ["behind"])
        #expect(!single.links.isAvailable)
        #expect(single.links.sections.isEmpty)
    }
}
#endif
