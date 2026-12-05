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
                in: [cell], edge: edge, visibleTop: visibleTop, fadeDepth: PinnedHeaderEdgeFade.height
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
            in: [cell], edge: 100, visibleTop: 20, fadeDepth: PinnedHeaderEdgeFade.height
        )
        #expect(cell.accessibilityElementsHidden)

        UKSongsViewController.updateRowSectionFades(
            in: [cell], edge: nil, visibleTop: 0, fadeDepth: 0
        )
        #expect(!cell.accessibilityElementsHidden, "a removed cut must restore the row")

        UKSongsViewController.updateRowSectionFades(
            in: [cell], edge: 100, visibleTop: 20, fadeDepth: PinnedHeaderEdgeFade.height
        )
        #expect(cell.accessibilityElementsHidden)

        cell.prepareForReuse()
        #expect(!cell.accessibilityElementsHidden, "a reused row must not retain the old cut")
    }

    @Test("A clear row has no layer mask and an unchanged fade writes no layers")
    func maskExistsOnlyForTheResolvedCut() {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        let fade = UKPinnedHeaderEdgeFade(maskedView: view)
        #expect(view.layer.mask == nil)

        fade.updateRow(top: 140, edge: 100, depth: 20)
        #expect(view.layer.mask == nil, "a row below the ramp must remain unmasked")

        fade.updateRow(top: 90, edge: 100, depth: 20)
        #expect(view.layer.mask != nil)
        let writes = fade.debugLayerWriteCount
        fade.updateRow(top: 90, edge: 100, depth: 20)
        #expect(fade.debugLayerWriteCount == writes, "the resolved mask state performed no new layer write")

        fade.updateRow(top: 140, edge: 100, depth: 20)
        #expect(view.layer.mask == nil, "leaving the band detaches the mask")
        fade.updateRow(top: 0, edge: nil, depth: 0)
        #expect(view.layer.mask == nil, "unpinning keeps the row unmasked")
    }

    @Test("Soft and hard row fades keep their existing gradient stops")
    func maskStopsKeepTheExistingAppearance() {
        func mask(depth: CGFloat) -> CAGradientLayer {
            let view = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
            let fade = UKPinnedHeaderEdgeFade(maskedView: view)
            fade.updateRow(top: 90, edge: 100, depth: depth)
            return view.layer.mask as! CAGradientLayer
        }
        func alpha(_ color: CGColor) -> CGFloat { color.components?.last ?? 0 }

        let soft = mask(depth: 20)
        #expect(soft.locations == [0, 0.1, 0.3, 1])
        #expect((soft.colors as! [CGColor]).map(alpha).map { abs($0) < 0.001 } == [true, true, false, false])
        #expect((soft.colors as! [CGColor]).map(alpha).suffix(2).allSatisfy { abs($0 - 1) < 0.001 })

        let hard = mask(depth: 0)
        #expect(hard.locations == [0, 0.1, 0.1, 1])
        #expect((hard.colors as! [CGColor]).map(alpha).map { abs($0) < 0.001 } == [true, true, false, false])
    }

    @Test("Notifications use the same attach, detach and reuse rule")
    func notificationsRowsShareMaskLifecycle() {
        let row = UKNotificationCell(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        row.layoutIfNeeded()
        #expect(row.contentView.layer.mask == nil)

        row.updateFade(frame: CGRect(x: 0, y: 90, width: 320, height: 100),
                       edge: 100, visibleTop: 0, fadeDepth: 20)
        #expect(row.contentView.layer.mask != nil)
        let writes = row.debugSectionFadeLayerWriteCount
        row.updateFade(frame: CGRect(x: 0, y: 90, width: 320, height: 100),
                       edge: 100, visibleTop: 0, fadeDepth: 20)
        #expect(row.debugSectionFadeLayerWriteCount == writes)

        row.updateFade(frame: CGRect(x: 0, y: 140, width: 320, height: 100),
                       edge: 100, visibleTop: 0, fadeDepth: 20)
        #expect(row.contentView.layer.mask == nil)
        row.updateFade(frame: CGRect(x: 0, y: 90, width: 320, height: 100),
                       edge: 100, visibleTop: 0, fadeDepth: 20)
        row.prepareForReuse()
        #expect(row.contentView.layer.mask == nil)
    }
}
#endif
