import Foundation
import Testing
@testable import FestivalCore

@Suite("First-run Compete hub measured fit")
struct FirstRunCompeteHubFitTests {
    @Test("Compete hub keeps complete rankings and balanced rivals at target boundaries")
    func targetBoundaries() {
        let ranking = Array(repeating: 48.0, count: 8)
        func solve(_ height: Double) -> FirstRunCompeteHubFit.Solution {
            FirstRunCompeteHubFit.solve(
                fitHeight: height,
                rankingRowHeights: ranking,
                playerRowHeight: 48,
                rivalRowHeight: 57,
                headingHeight: 22
            )
        }
        #expect(solve(229).rankingRows == 3)
        #expect(solve(229).rivals == .init(above: 1, below: 1))
        #expect(solve(273).rankingRows == 4)
        #expect(solve(273).rivals == .init(above: 2, below: 1))
        #expect(solve(390).rankingRows == 6)
        #expect(solve(390).rivals == .init(above: 3, below: 2))
        #expect(solve(186).rankingRows == 2)
        #expect(solve(186).rivals == .init(above: 1, below: 1))
        #expect(solve(185.99).rivals == nil)
        #expect(solve(47).rankingRows == nil)
    }

    @Test("Compete hub uses real row measurements and never caps pools at a layout class")
    func maximalMeasuredFit() {
        let solution = FirstRunCompeteHubFit.solve(
            fitHeight: 1_000,
            rankingRowHeights: Array(repeating: 48.0, count: 8),
            playerRowHeight: 64,
            rivalRowHeight: 10,
            headingHeight: 10,
            pool: 6
        )
        #expect(solution.rankingRows == 8)
        #expect(solution.rivals == .init(above: 6, below: 6))

        let tall = FirstRunCompeteHubFit.solve(
            fitHeight: 64,
            rankingRowHeights: [80],
            playerRowHeight: 64,
            rivalRowHeight: 80,
            headingHeight: 20
        )
        #expect(tall.rankingRows == 0)
        #expect(tall.rivals == nil)
    }

    @Test("The Compete hub never drops its Lead heading from the ranking sample")
    func rankingSampleRequiresLeadHeader() {
        let minimum = 38.0 + 8.0 + 48.0
        let solve: (Double) -> FirstRunCompeteHubFit.Solution = { height in
            FirstRunCompeteHubFit.solve(
                fitHeight: height,
                rankingRowHeights: [48],
                playerRowHeight: 48,
                rankingHeaderHeight: 38,
                rivalRowHeight: 57,
                headingHeight: 22
            )
        }
        #expect(solve(minimum - 0.01).rankingRows == nil)
        #expect(solve(minimum).rankingRows == 0)
        #expect(solve(minimum).rankingHeight == minimum)
        #expect(solve(minimum + 49).rankingRows == 1)
    }
}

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

    @Test("Rival rows retain the verbatim head-to-head identity")
    func keyDrifterIdentity() {
        #expect(FirstRunRivalDemoCopy.headToHeadRival == "KeyDrifter")
    }
}

private struct Identified: Identifiable {
    let id: String
}
