import Foundation
import Testing
@testable import FestivalUI

@Test func innerDuoReservedRegionChangesTrackWithoutPoseOrWindowChanges() {
    let size = CGSize(width: 951, height: 669)
    let flat = DeviceLayout.resolve(LayoutSignals(
        size: size, widthClass: .regular, verticalBarEdge: .trailing, hinge: .fullyOpen
    ))
    let book = DeviceLayout.resolve(LayoutSignals(
        size: size, widthClass: .regular, verticalBarEdge: .trailing, hinge: .partiallyOpen,
        divisions: [CGRect(x: 455, y: 0, width: 41, height: 669)]
    ))
    let movedBook = DeviceLayout.resolve(LayoutSignals(
        size: size, widthClass: .regular, verticalBarEdge: .trailing, hinge: .partiallyOpen,
        divisions: [CGRect(x: 457, y: 0, width: 38, height: 669)]
    ))

    #expect(DuoScrollReflowPolicy.tracks(from: flat, to: book))
    #expect(DuoScrollReflowPolicy.tracks(from: book, to: movedBook))
    #expect(!DuoScrollReflowPolicy.tracks(
        from: DeviceLayout.standardPhone,
        to: DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 834, height: 1194), widthClass: .regular
        ))
    ))
    #expect(!DuoScrollReflowPolicy.tracks(from: flat, to: flat))
    #expect(!DuoScrollReflowPolicy.tracks(from: DeviceLayout.standardPhone, to: flat))
}

@Test @MainActor func scrollReflowCompletesOnceWhenTrailingPaneLaysOutFirst() {
    var order: [String] = []
    let pass = DuoScrollReflowPolicy.Pass(["leading", "trailing"])
    #expect(!pass.restore(where: { $0 == "trailing" }) { order.append($0) })
    #expect(pass.restore(where: { $0 == "leading" }) { order.append($0) })
    #expect(!pass.restore(where: { $0 == "trailing" }) { _ in Issue.record("Duplicate callback") })
    #expect(order == ["trailing", "leading"])
}

@Test @MainActor func scrollReflowFinishesAfterNestedLayoutReturns() {
    let pass = DuoScrollReflowPolicy.Pass(["leading", "trailing"])
    let complete = pass.restore(where: { $0 == "leading" }) { leading in
        #expect(!pass.restore(where: { $0 == "leading" }) { _ in Issue.record("Re-entered active pane") })
        #expect(!pass.restore(where: { $0 == "trailing" }) { $0 += "-restored" })
        leading += "-restored"
    }
    #expect(complete)
    #expect(pass.snapshots == ["leading-restored", "trailing-restored"])
}

@Test @MainActor func animatedScrollReflowCorrectsEveryInFlightLayoutBeforeSettling() {
    let pass = DuoScrollReflowPolicy.Pass(["anchor"])
    #expect(pass.sample(where: { $0 == "anchor" }) { $0 += "-1" })
    #expect(pass.sample(where: { $0 == "anchor-1" }) { $0 += "-2" })
    #expect(pass.snapshots == ["anchor-1-2"])
    #expect(pass.settle(where: { $0 == "anchor-1-2" }))
    #expect(!pass.sample(where: { _ in true }) { _ in Issue.record("Settled twice") })
}

@Test func horizontalReflowTranslationNeverCarriesVerticalFlight() throws {
    let offset = try #require(DuoScrollReflowPolicy.horizontalTransitionOffset(
        presentedMinX: 312, targetMinX: 284
    ))
    #expect(offset == CGPoint(x: 28, y: 0))
    #expect(DuoScrollReflowPolicy.horizontalTransitionOffset(
        presentedMinX: 10.25, targetMinX: 10
    ) == nil)
    #expect(DuoScrollReflowPolicy.horizontalTransitionOffset(
        presentedMinX: .nan, targetMinX: 10
    ) == nil)
}

@Test func scrollCorrectionUsesASignedSemanticDeltaAndClampsToTheNewRange() throws {
    let moved = try #require(DuoScrollReflowPolicy.correction(
        capturedViewportY: 72, currentViewportY: 106, offset: 800,
        minimumOffset: -20, maximumOffset: 1500
    ))
    #expect(moved.offset == 834)
    #expect(moved.delta == 34)

    let movedBack = try #require(DuoScrollReflowPolicy.correction(
        capturedViewportY: 72, currentViewportY: 36, offset: 800,
        minimumOffset: -20, maximumOffset: 1500
    ))
    #expect(movedBack.offset == 764)
    #expect(movedBack.delta == -36)

    let clamped = try #require(DuoScrollReflowPolicy.correction(
        capturedViewportY: 72, currentViewportY: 5000, offset: 1400,
        minimumOffset: 0, maximumOffset: 1800
    ))
    #expect(clamped.offset == 1800)
    #expect(clamped.delta == 400)
}

@Test func scrollCorrectionRejectsNonFiniteAndInvalidRanges() {
    #expect(DuoScrollReflowPolicy.correction(
        capturedViewportY: .nan, currentViewportY: 10, offset: 100,
        minimumOffset: 0, maximumOffset: 500
    ) == nil)
    #expect(DuoScrollReflowPolicy.correction(
        capturedViewportY: 10, currentViewportY: 20, offset: 100,
        minimumOffset: 500, maximumOffset: 100
    ) == nil)
}
