#if os(iOS)
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

/// Pure modal policy exercised by the iOS app-hosted unit-test target.
@Suite("FirstRun modal policy")
struct FirstRunModalPolicyTests {
    @Test func targetMatrixChoosesMeasuredLayouts() {
        let targets: [(width: Double, height: Double, leading: Double, trailing: Double, text: Double,
                       footer: Double, arrangement: FirstRunModalLayout.Arrangement, stage: Double)] = [
            (667, 331, 24, 24, 120, 110, .split, 241),
            (834, 375, 24, 24, 120, 110, .split, 285),
            (520, 664, 24, 24, 120, 110, .stacked, 402),
            (396, 588, 24, 0, 144, 106, .stacked, 306),
            (606, 402, 24, 0, 112, 110, .split, 312),
            (520, 584, 24, 24, 120, 110, .stacked, 322),
            (520, 545, 24, 24, 112, 110, .stacked, 291),
        ]
        for target in targets {
            let plan = FirstRunModalLayout.solve(.init(
                width: target.width, height: target.height,
                leadingMargin: target.leading, trailingMargin: target.trailing,
                stackedNarrationHeight: target.text, splitNarrationHeight: target.text,
                minimumNarrationLineHeight: 22, minimumDemoHeight: 180,
                preferredDemoHeight: 300, stackedFooterHeight: target.footer
            ))
            #expect(plan.arrangement == target.arrangement)
            #expect(abs(plan.stage.height - target.stage) < 1)
            #expect(plan.stage.x >= 0 && plan.stage.y >= 0)
            #expect(plan.footer.y + plan.footer.height <= target.height + 0.001)
        }
    }

    @Test func measuredFallbackKeepsNarrationReachable() {
        let narration = FirstRunModalLayout.solve(.init(
            width: 348, height: 300, leadingMargin: 16, trailingMargin: 16,
            stackedNarrationHeight: 300, splitNarrationHeight: 300,
            minimumNarrationLineHeight: 24, minimumDemoHeight: 180,
            preferredDemoHeight: 300, stackedFooterHeight: 106
        ))
        #expect(narration.scrollMode == .narration)
        #expect(narration.stage.height == 180)

        let body = FirstRunModalLayout.solve(.init(
            width: 320, height: 180, leadingMargin: 16, trailingMargin: 16,
            stackedNarrationHeight: 300, splitNarrationHeight: 300,
            minimumNarrationLineHeight: 24, minimumDemoHeight: 180,
            preferredDemoHeight: 300, stackedFooterHeight: 106
        ))
        #expect(body.scrollMode == .body)

        let single = FirstRunModalLayout.solve(.init(
            width: 390, height: 300, leadingMargin: 16, trailingMargin: 16,
            stackedNarrationHeight: 300, splitNarrationHeight: 300,
            minimumNarrationLineHeight: 24, minimumDemoHeight: 180,
            preferredDemoHeight: 300, stackedFooterHeight: 108,
            inlineFooterHeight: 104, singleSlide: true
        ))
        #expect(single.footerArrangement == .single)
    }

    @Test func sizingAndFitMathMatchTheWebReference() {
        let form = FirstRunModalSizing.regular(
            windowWidth: 834, windowHeight: 1_210, safeWidth: 834, safeHeight: 1_210,
            navigationBarHeight: 56, narrationHeight: 120, preferredDemoHeight: 300
        )
        #expect(form.width == 520 && form.height == 720)
        #expect(FirstRunModalSizing.compactDetent(maximum: 600, needed: 500) == 516)
        #expect(FirstRunModalSizing.compactDetent(maximum: 600, needed: 626) == 600)
        let rect = FirstRunDemoFit.fittedRect(
            availableWidth: 240, availableHeight: 180,
            designWidth: 480, designHeight: 240
        )
        #expect(rect.x == 0 && rect.y == 30 && rect.width == 240 && rect.height == 120)
    }

    @Test func motionAndStateDropBusyInput() {
        #expect(FirstRunMotion.exitSeconds == 0.2)
        #expect(FirstRunMotion.entranceSeconds == 0.4)
        #expect(FirstRunMotion.swipeThreshold == 50)
        #expect(FirstRunMotion.dotSeconds == 0.2)
        #expect(FirstRunMotion.activeDotScale == 1.25)
        #expect(FirstRunMotion.presentationSeconds == 0.3)
        var state = FirstRunCarouselState(count: 3)
        let openingRequest = state.request(1)
        let opened = state.finishOpening()
        let accepted = state.request(1)
        let busyRequest = state.request(2)
        let committed = state.commitFade()
        let reversal = state.request(0)
        let cancelled = state.cancelFade()
        #expect(!openingRequest && opened && accepted && !busyRequest)
        #expect(committed == 1 && reversal && cancelled && state.index == 1)

        var single = FirstRunCarouselState(count: 1)
        let openedSingle = single.finishOpening()
        let lastPageForward = single.request(1)
        #expect(openedSingle && !lastPageForward)

        var closing = FirstRunCarouselState(count: 2)
        let closingOpened = closing.finishOpening()
        let closingRequested = closing.request(1)
        let closeDuringFade = closing.dismiss()
        #expect(closingOpened && closingRequested && closeDuringFade)
        #expect(closing.index == 0 && closing.phase == .dismissing)
    }

    @Test func orientationOverrideNeedsTheExactDebugValue() {
        #expect(OrientationPolicy.debugAll(in: ["FST_DEBUG_ORIENTATIONS": "all"]))
        #expect(!OrientationPolicy.debugAll(in: ["FST_DEBUG_ORIENTATIONS": "ALL"]))
        #expect(OrientationPolicy.supported(
            declared: .portrait, hasHinge: false, debugAll: true
        ) == .all)
        #expect(OrientationPolicy.supported(
            declared: .portrait, hasHinge: false, debugAll: false
        ) == .portrait)
    }
}
#endif
