import Foundation
import Testing
@testable import FestivalCore

@Suite("First-run measured demo fit")
struct FirstRunDemoFitPolicyTests {
    @Test("Song rows fit only complete measured prefixes including caption chrome")
    func songRowsUseMeasuredPrefixes() {
        #expect(FirstRunDemoRowsFit.count(
            availableHeight: 288, rowHeights: [64, 64, 64, 64],
            spacing: 4, localChromeHeight: 20
        ) == 4)
        #expect(FirstRunDemoRowsFit.count(
            availableHeight: 287, rowHeights: [64, 64, 64, 64],
            spacing: 4, localChromeHeight: 20
        ) == 3)
        #expect(FirstRunDemoRowsFit.count(
            availableHeight: 83, rowHeights: [64], spacing: 4, localChromeHeight: 20
        ) == 0)
    }

    @Test("Filter fit uses heading rows, no-heading rows, then selector-only")
    func filterBranchOrder() {
        let headed = FirstRunFilterDemoFit.solve(
            availableHeight: 160, hasSelection: true, selectorHeight: 64,
            headingHeight: 22, selectorGap: 8, headingGap: 4,
            rowHeights: [54, 70]
        )
        #expect(headed == .init(showsHeading: true, rowCount: 1))

        let unheaded = FirstRunFilterDemoFit.solve(
            availableHeight: 142, hasSelection: true, selectorHeight: 64,
            headingHeight: 22, selectorGap: 8, headingGap: 4,
            rowHeights: [70, 70]
        )
        #expect(unheaded == .init(showsHeading: false, rowCount: 1))

        #expect(FirstRunFilterDemoFit.solve(
            availableHeight: 70, hasSelection: true, selectorHeight: 64,
            headingHeight: 22, selectorGap: 8, headingGap: 4,
            rowHeights: [54]
        ) == .init(showsHeading: false, rowCount: 0))
        #expect(FirstRunFilterDemoFit.solve(
            availableHeight: 300, hasSelection: false, selectorHeight: 64,
            headingHeight: 22, selectorGap: 8, headingGap: 4,
            rowHeights: [54]
        ) == .init(showsHeading: false, rowCount: 0))
    }
}
