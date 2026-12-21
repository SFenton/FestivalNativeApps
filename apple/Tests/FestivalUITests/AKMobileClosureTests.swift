import CoreGraphics
import Testing
@testable import FestivalUI

struct AKMobileClosureTests {
    @Test func flatDuoRailFreeSpaceMidpointUsesTheMeasuredInnerSpan() {
        let layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 900), widthClass: .regular,
            safeAreaInsets: FestivalEdgeInsets(trailing: 84),
            verticalBarEdge: .trailing, hinge: .fullyOpen,
            hinges: [CGRect(x: 455, y: 0, width: 40, height: 900)]
        ))
        let inner = HorizontalSpan(minX: 16, maxX: 851)

        #expect(layout.splitHinge == nil)
        #expect(layout.freeSpan() == 0...867)
        #expect(layout.screenDivide()?.midX == 433.5)
        #expect(layout.screenDivide(flatContentFrame: CGRect(x: inner.minX, y: 0, width: inner.width, height: 900))?.midX == 433.5)
        #expect(layout.freeSpan(layoutDirection: .rightToLeft) == 84...951)
        #expect(layout.screenDivide(layoutDirection: .rightToLeft)?.midX == 517.5)
        #expect(HingeColumns.band(span: inner, fold: layout.splitHinge, gutter: 12, minimumSide: 120) == nil)
    }

    @Test func adaptiveDuoColumnsReflowAtTheMeasuredWidthBoundary() throws {
        let hinge = CGRect(x: 455, y: 0, width: 40, height: 900)
        let wide = HorizontalSpan(minX: 16, maxX: 851)
        let narrow = HorizontalSpan(minX: 16, maxX: 716)

        let twoColumns = HingeColumns.adaptiveBand(
            span: wide, fold: hinge, gutter: 12, minimum: 360
        )
        let singleColumn = HingeColumns.adaptiveBand(
            span: narrow, fold: hinge, gutter: 12, minimum: 360
        )
        let restored = HingeColumns.adaptiveBand(
            span: wide, fold: hinge, gutter: 12, minimum: 360
        )

        #expect(singleColumn == nil)
        #expect(restored == twoColumns)
        #expect(HingeColumns.fitCount(
            width: narrow.width, minimum: 360, spacing: 12
        ) == 1)
        #expect(HingeColumns.fitCount(
            width: wide.width, minimum: 360, spacing: 12
        ) == 2)
        let band = try #require(twoColumns)
        let spec = HingeColumns.spec(band: band, spacing: 12, perSide: .fit(minimum: 360))
        #expect(spec.offsets == [0, 479])
        #expect(spec.widths == [439, 356])
    }
}
