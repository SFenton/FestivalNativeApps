import Foundation
import Testing
@testable import FestivalCore

@Suite("First-run measured demo fit")
struct FirstRunDemoFitPolicyTests {
    @Test("P16 keeps a complete 56 pt identity specimen stage")
    func switchProfileSpecimenKeepsMeasuredFloor() {
        let slide = FirstRunCatalog.statistics.first {
            $0.id == "statistics-switch-profile"
        }
        #expect(slide != nil)
        let plan = FirstRunModalLayout.solve(.init(
            width: 375, height: 430, stackedNarrationHeight: 100,
            splitNarrationHeight: 100, minimumNarrationLineHeight: 20,
            minimumDemoHeight: 56, minimumDemoWidth: 0, preferredDemoHeight: 56,
            stackedFooterHeight: 60, inlineFooterHeight: 60
        ))
        #expect(plan.stage.height >= 56)
        #expect(plan.footer.height == FirstRunModalLayout.footerHeight)
    }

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

    @Test("Infinite scroll advances raw display time and wraps exactly")
    func infiniteScrollAdvance() {
        #expect(FirstRunAutoScroll.advance(offset: 299.5, dt: 1 / 60, maxOffset: 300) == 0)
        #expect(FirstRunAutoScroll.advance(offset: 0, dt: 1 / 60, maxOffset: 300) == 0.5)
        #expect(FirstRunAutoScroll.advance(offset: 0, dt: 1, maxOffset: 300) == 30)
        #expect(FirstRunAutoScroll.advance(offset: 10, dt: 1, maxOffset: 0) == 0)
    }

    @Test("Infinite scroll treats Low Data as an artwork-only hold")
    func infiniteScrollPlayback() {
        func playback(
            reduceMotion: Bool = false, still: Bool = false,
            opaque: Bool = false, scene: Bool = true, lowData: Bool = false, maxOffset: Double = 300
        ) -> InfiniteScrollPlayback {
            .init(
                isActiveSlide: true, reduceMotion: reduceMotion, stillBackground: still,
                opaqueCard: opaque, sceneActive: scene, lowData: lowData, maxOffset: maxOffset
            )
        }
        #expect(!playback(reduceMotion: true).glides)
        #expect(!playback(still: true).glides)
        #expect(!playback(opaque: true).glides)
        #expect(!playback(scene: false).glides)
        #expect(playback(lowData: true).glides)
        #expect(!playback(lowData: true).showsArtwork)
        #expect(playback(reduceMotion: true).showsArtwork)
    }

    @Test("Stat grids fit whole rows at exact boundaries")
    func statGridWholeRows() {
        #expect(StatGridColumns.fittedRows(
            rowHeights: [66, 74, 66], spacing: 8, available: 222
        ) == 3)
        #expect(StatGridColumns.fittedRows(
            rowHeights: [66, 74, 66], spacing: 8, available: 221.9
        ) == 2)
        #expect(StatGridColumns.fittedRows(
            rowHeights: [66], spacing: 8, available: 65
        ) == 0)
        #expect(StatGridColumns.fittedRows(
            rowHeights: [], spacing: 8, available: 300
        ) == 0)
    }

    @Test("A card prefix requires its complete first item")
    func cardPrefix() {
        #expect(FirstRunDemoFit.prefixCount(
            available: 214.33, fixed: 34.33, items: [45, 45, 45, 45]
        ) == 4)
        #expect(FirstRunDemoFit.prefixCount(
            available: 214.32, fixed: 34.33, items: [45, 45, 45, 45]
        ) == 3)
        #expect(FirstRunDemoFit.prefixCount(
            available: 79.32, fixed: 34.33, items: [45]
        ) == nil)
        #expect(FirstRunDemoFit.prefixCount(
            available: 79.33, fixed: 34.33, items: [45]
        ) == 1)
    }
}
