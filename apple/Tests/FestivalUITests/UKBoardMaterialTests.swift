import Foundation
#if os(iOS)
import UIKit
#endif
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
        #expect(UKBoardMaterialPolicy.materialColumns(
            rowFrames: frames, columnCount: 2, separateCards: true
        ).isEmpty)
    }

    #if os(iOS)
    @Test("Two-column boards draw each row as its own card")
    func twoColumnBoardUsesIndividualRowCards() throws {
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 640, height: 640))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let board = UKBoardView(
            gateKey: 0, isLoading: false, spinnerLabel: "Rankings",
            spinnerIdentifier: nil, retainsFrame: false, shell: nil
        )
        host.view.ukPin(board)
        host.view.layoutIfNeeded()
        let rows = (0..<5).map { index in
            (
                id: "row-\(index)",
                row: UKLeaderboardRow(
                    kind: .ranking,
                    make: {
                        let view = UKLabel("Row \(index)", style: .body)
                        view.heightAnchor.constraint(equalToConstant: 48).isActive = true
                        return view
                    },
                    apply: { _ in }
                )
            )
        }
        board.setColumns(2)
        board.setContent(headViews: [], rowItems: rows)
        board.collectionView.layoutIfNeeded()
        host.view.layoutIfNeeded()

        let cells = try #require(board.collectionView.visibleCells as? [UKLeaderboardRowCell])
        #expect(cells.count == 5)
        #expect(cells.allSatisfy { $0.ownsMaterial })
        #expect(board.materialColumns().isEmpty)
        let frames = (0..<5).compactMap { board.rowFrame("row-\($0)") }
        #expect(frames.count == 5)
        #expect(abs(frames[0].minY - frames[1].minY) <= 0.5)
        #expect(frames[2].minY >= frames[1].maxY + UKLeaderboardMetrics.rowGap - 0.5)

        board.setColumns(1)
        board.collectionView.layoutIfNeeded()
        #expect(board.materialColumns().count == 1)
        #expect(
            board.collectionView.visibleCells.compactMap { $0 as? UKLeaderboardRowCell }
                .allSatisfy { !$0.ownsMaterial }
        )
    }
    #endif

    @Test("Reduce Transparency and the in-app toggles resolve to an opaque card; system Increase Contrast does not")
    func opaqueCardInputs() {
        let cases = [(true, false, false), (false, true, false), (false, false, true)]
        for (systemTransparency, appTransparency, appContrast) in cases {
            #expect(UKBoardMaterialPolicy.cardIsOpaque(
                systemReduceTransparency: systemTransparency,
                lessTransparency: appTransparency, moreContrast: appContrast
            ))
        }
        #expect(!UKBoardMaterialPolicy.cardIsOpaque(
            systemReduceTransparency: false, lessTransparency: false, moreContrast: false
        ))
    }

    @Test("The no-blur grouped surface remains one material per column, not per row")
    func noBlurGroupedStructureUsesColumnCount() {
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
