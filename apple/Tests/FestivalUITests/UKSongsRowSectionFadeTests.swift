#if os(iOS)
import CoreGraphics
import Testing
import UIKit
@testable import FestivalUI

@MainActor
@Suite("UIKit Songs row section fade")
struct UKSongsRowSectionFadeTests {
    @Test("The controller seam keeps the shared on-screen cut rule")
    func controllerSeamUsesSharedCutRule() {
        let cell = UKSongRowCell(frame: .zero)
        let edge: CGFloat = 100
        let visibleTop: CGFloat = 20

        func apply(frame: CGRect) {
            cell.frame = frame
            UKSongsViewController.updateRowSectionFades(
                in: [cell], edge: edge, visibleTop: visibleTop, scrollOffset: edge
            )
        }

        apply(frame: CGRect(x: 0, y: 40, width: 320, height: 60))
        #expect(cell.accessibilityElementsHidden, "a fully cut row still inside the viewport must be hidden")

        apply(frame: CGRect(x: 0, y: 40.5, width: 320, height: 60))
        #expect(cell.accessibilityElementsHidden, "half-point layout rounding must keep the row hidden")

        apply(frame: CGRect(x: 0, y: 40.75, width: 320, height: 60))
        #expect(!cell.accessibilityElementsHidden, "a row genuinely below the edge must stay readable")

        apply(frame: CGRect(x: 0, y: -40, width: 320, height: 50))
        #expect(!cell.accessibilityElementsHidden, "an entirely offscreen row is left to platform scrolling")
    }

    @Test("Clearing the edge and reusing a cell remove stale hidden state")
    func clearingAndReuseRemoveStaleHiddenState() {
        let cell = UKSongRowCell(frame: CGRect(x: 0, y: 40, width: 320, height: 60))
        #expect(!cell.accessibilityElementsHidden, "a first display starts readable")

        UKSongsViewController.updateRowSectionFades(
            in: [cell], edge: 100, visibleTop: 20, scrollOffset: 100
        )
        #expect(cell.accessibilityElementsHidden)

        UKSongsViewController.updateRowSectionFades(
            in: [cell], edge: nil, visibleTop: 0, scrollOffset: 0
        )
        #expect(!cell.accessibilityElementsHidden, "a removed cut must restore the row")

        UKSongsViewController.updateRowSectionFades(
            in: [cell], edge: 100, visibleTop: 20, scrollOffset: 100
        )
        #expect(cell.accessibilityElementsHidden)

        cell.prepareForReuse()
        #expect(!cell.accessibilityElementsHidden, "a reused row must not retain the old cut")
    }
}
#endif
