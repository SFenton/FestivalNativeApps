import Foundation
import Testing
@testable import FestivalCore

@Suite("First-run Rivals measured fit")
struct FirstRunRivalDemoPolicyTests {
    @Test("Rivals overview is maximal, splits evenly, and caps each pool at six")
    func overviewFit() {
        let exact = FirstRunRivalGroupsFit.solve(
            availableHeight: 354, rowHeight: 57, headerHeight: 21
        )
        #expect(exact == .init(layout: .sections(above: 3, below: 2), height: 354, fits: true))
        #expect(FirstRunRivalGroupsFit.solve(
            availableHeight: 353.9, rowHeight: 57, headerHeight: 21
        ).layout == .sections(above: 2, below: 2))
        #expect(FirstRunRivalGroupsFit.solve(
            availableHeight: 86, rowHeight: 57, headerHeight: 21
        ) == .init(layout: .compact, height: 86, fits: true))
        #expect(!FirstRunRivalGroupsFit.solve(
            availableHeight: 85.9, rowHeight: 57, headerHeight: 21
        ).fits)
        let largest = FirstRunRivalGroupsFit.solve(
            availableHeight: 10_000, rowHeight: 10, headerHeight: 10
        )
        #expect(largest.layout == .sections(above: 6, below: 6))
    }

    @Test("Instrument fit uses whole sections and equality boundaries")
    func instrumentsFit() {
        let double = FirstRunRivalsInstrumentsLayout.sectionHeight(
            rows: 2, header: 36, row: 58, hairline: 1
        )
        #expect(double == 161)
        #expect(FirstRunRivalsInstrumentsLayout.solve(
            stageHeight: double - 0.1, header: 36, row: 58
        ).mode == .single)
        #expect(FirstRunRivalsInstrumentsLayout.solve(
            stageHeight: double, header: 36, row: 58
        ).mode == .double)
        #expect(FirstRunRivalsInstrumentsLayout.solve(
            stageHeight: 331.9, header: 36, row: 58
        ).sections == 1)
        #expect(FirstRunRivalsInstrumentsLayout.solve(
            stageHeight: 332, header: 36, row: 58
        ).sections == 2)
        #expect(!FirstRunRivalsInstrumentsLayout.solve(
            stageHeight: 101.9, header: 36, row: 58
        ).fits)
    }

    @Test("Head-to-head fit returns complete row prefixes and one compact sample")
    func detailFit() {
        let one = FirstRunRivalsDetailFit.height(rows: 1, header: 22, row: 84)
        let two = FirstRunRivalsDetailFit.height(rows: 2, header: 22, row: 84)
        #expect(FirstRunRivalsDetailFit.count(
            availableHeight: two - 0.1, header: 22, row: 84, poolCount: 4
        ) == 1)
        #expect(FirstRunRivalsDetailFit.count(
            availableHeight: two, header: 22, row: 84, poolCount: 4
        ) == 2)
        #expect(FirstRunRivalsDetailFit.count(
            availableHeight: one - 0.1, header: 22, row: 84, poolCount: 4
        ) == 1)
        #expect(FirstRunRivalsDetailFit.count(
            availableHeight: 1_000, header: 22, row: 84, poolCount: 4
        ) == 4)
    }

    @Test("Window resize preserves the committed start")
    func windowResizeKeepsAnchor() {
        var rotation = FirstRunWindowRotation(pool: [
            Identified(id: "a"), Identified(id: "b"), Identified(id: "c"),
            Identified(id: "d"), Identified(id: "e"), Identified(id: "f"),
        ], count: 2)
        rotation.advance()
        rotation.resize(visible: 3)
        #expect(rotation.rows.map(\.id) == ["c", "d", "e"])
        rotation.resize(visible: 1)
        #expect(rotation.rows.map(\.id) == ["c"])
    }

    @Test("Rivals guide cadence remains five seconds start-to-start")
    func fiveSecondCadence() {
        #expect(FirstRunDemoTiming.swapInterval == .milliseconds(5_000))
        #expect(FirstRunDemoTiming.fade == .milliseconds(400))
    }
}

private struct Identified: Identifiable {
    let id: String
}
