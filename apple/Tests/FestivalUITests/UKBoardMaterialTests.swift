import Foundation
import Testing
@testable import FestivalUI

@MainActor
@Suite("UIKit board column materials")
struct UKBoardMaterialTests {
    @Test("One column owns one material spanning every self-sized row")
    func oneColumnSpansRows() {
        let frames = [
            CGRect(x: 16, y: 100, width: 350, height: 48),
            CGRect(x: 16, y: 149, width: 350, height: 86),
            CGRect(x: 16, y: 236, width: 350, height: 64),
        ]
        let result = UKBoardMaterialPolicy.materialColumns(
            rowFrames: frames, columnCount: 1, separateCards: false
        )
        #expect(result.count == 1)
        #expect(result[0].frame == CGRect(x: 16, y: 100, width: 350, height: 200))
        #expect(result[0].firstRowHeight == 48)
    }

    @Test("Two columns each own one material for odd and even row counts")
    func twoColumnsKeepUnevenLastRows() {
        let width: CGFloat = 180
        let rowHeight: CGFloat = 48
        func frame(_ index: Int) -> CGRect {
            let column = index % 2
            return CGRect(
                x: column == 0 ? 16 : 220,
                y: 100 + CGFloat(index / 2) * (rowHeight + 1),
                width: width, height: rowHeight
            )
        }
        let even = UKBoardMaterialPolicy.materialColumns(
            rowFrames: (0..<6).map(frame), columnCount: 2, separateCards: false
        )
        #expect(even.count == 2)
        #expect(even[0].frame.maxY == even[1].frame.maxY)
        #expect(even.allSatisfy { $0.frame.height == 146 })

        let odd = UKBoardMaterialPolicy.materialColumns(
            rowFrames: (0..<5).map(frame), columnCount: 2, separateCards: false
        )
        #expect(odd.count == 2)
        #expect(odd[0].frame.maxY - odd[1].frame.maxY == rowHeight + 1)
        #expect(odd[1].frame.height == 97)
    }

    @Test("The hinge gutter stays between the two material frames")
    func hingeBandRemainsOutsideMaterials() {
        let frames = [
            CGRect(x: 16, y: 80, width: 447, height: 64),
            CGRect(x: 503, y: 80, width: 432, height: 64),
            CGRect(x: 16, y: 145, width: 447, height: 104),
            CGRect(x: 503, y: 145, width: 432, height: 104),
        ]
        let result = UKBoardMaterialPolicy.materialColumns(
            rowFrames: frames, columnCount: 2, separateCards: false
        )
        #expect(result[0].frame.maxX == 463)
        #expect(result[1].frame.minX == 503)
        #expect(result[1].frame.minX - result[0].frame.maxX == 40)
        #expect(result[0].firstRowHeight == 64)
        #expect(result[1].firstRowHeight == 64)
    }

    @Test("Separate-card boards keep no group decoration")
    func separateCardsStayUntouched() {
        let frames = (0..<8).map {
            CGRect(x: 16, y: 50 + CGFloat($0) * 60, width: 350, height: 48)
        }
        #expect(UKBoardMaterialPolicy.materialColumns(
            rowFrames: frames, columnCount: 1, separateCards: true
        ).isEmpty)
    }

    @Test("Each of the four accessibility flags resolves to an opaque card")
    func allAccessibilityFlagsUseOpaqueCards() {
        let cases = [
            (true, false, false, false),
            (false, true, false, false),
            (false, false, true, false),
            (false, false, false, true),
        ]
        for (systemTransparency, systemContrast, appTransparency, appContrast) in cases {
            #expect(UKBoardMaterialPolicy.cardIsOpaque(
                systemReduceTransparency: systemTransparency,
                systemIncreasedContrast: systemContrast,
                lessTransparency: appTransparency,
                moreContrast: appContrast
            ))
        }
        #expect(!UKBoardMaterialPolicy.cardIsOpaque(
            systemReduceTransparency: false, systemIncreasedContrast: false,
            lessTransparency: false, moreContrast: false
        ))
    }

    @Test("A grouped board creates one material per column, not per row")
    func groupedStructureUsesColumnCount() {
        let frames = (0..<12).map {
            CGRect(
                x: $0.isMultiple(of: 2) ? 16 : 210,
                y: 100 + CGFloat($0 / 2) * 49,
                width: 170, height: 48
            )
        }
        let materials = UKBoardMaterialPolicy.materialColumns(
            rowFrames: frames, columnCount: 2, separateCards: false
        )
        #expect(materials.count == 2)
        #expect(materials.count < frames.count)
    }
}
