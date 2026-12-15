import Foundation
import Testing
@testable import FestivalCore

// MARK: - Target geometry

@Suite("FirstRun modal policy")
struct FirstRunModalTests {

@Test func modalLayoutFitsTheFirstRunTargetMatrix() {
    let cases: [(
        name: String, width: Double, height: Double, leading: Double, trailing: Double,
        stackedText: Double, footer: Double, arrangement: FirstRunModalLayout.Arrangement,
        stageHeight: Double
    )] = [
        ("SE landscape", 619, 331, 24, 24, 120, 60, .split, 247),
        ("Pro Max landscape", 720, 375, 24, 24, 120, 60, .split, 291),
        ("iPad portrait", 520 - 48, 720 - 56, 0, 0, 120, 60, .stacked, 440),
        ("Duo folded portrait", 348, 588, 0, 0, 144, 60, .stacked, 352),
        ("Duo folded landscape", 582, 402, 0, 0, 112, 60, .split, 318),
        ("Duo inner portrait", 520 - 48, 640 - 56, 0, 0, 120, 60, .stacked, 372),
        ("Duo inner landscape", 520 - 48, 601 - 56, 0, 0, 112, 60, .stacked, 341),
    ]

    for item in cases {
        let plan = FirstRunModalLayout.solve(.init(
            width: item.width, height: item.height,
            leadingMargin: item.leading, trailingMargin: item.trailing,
            stackedNarrationHeight: item.stackedText,
            splitNarrationHeight: item.stackedText,
            minimumNarrationLineHeight: 22,
            minimumDemoHeight: 180, preferredDemoHeight: 300,
            stackedFooterHeight: item.footer
        ))
        #expect(plan.arrangement == item.arrangement, "\(item.name)")
        #expect(abs(plan.stage.height - item.stageHeight) < 1, "\(item.name): \(plan.stage.height)")
        #expect(plan.stage.x >= 0 && plan.stage.y >= 0)
        #expect(plan.stage.width > 0 && plan.narration.height > 0)
        #expect(plan.footer.height == 60)
        #expect(
            plan.footer.width == min(
                720, max(0, item.width - item.leading - item.trailing)
            )
        )
        #expect(plan.footer.y + plan.footer.height <= item.height + 0.001)
    }
}

@Test func modalLayoutRejectsTooNarrowSplitsAndCountsTheRailOnce() {
    let input = FirstRunModalLayout.Input(
        width: 348, height: 588, leadingMargin: 24, trailingMargin: 0,
        stackedNarrationHeight: 144, splitNarrationHeight: 144,
        minimumNarrationLineHeight: 22, minimumDemoHeight: 180,
        preferredDemoHeight: 300, stackedFooterHeight: 106
    )
    let plan = FirstRunModalLayout.solve(input)
    #expect(plan.arrangement == .stacked)
    #expect(plan.leadingMargin == 24 && plan.trailingMargin == 0)
    #expect(plan.stage.x == 24 && plan.stage.width == 324)
}

@Test func modalLayoutFallsBackToNarrationAndThenBodyScrolling() {
    let narrationOnly = FirstRunModalLayout.solve(.init(
        width: 348, height: 300, leadingMargin: 16, trailingMargin: 16,
        stackedNarrationHeight: 300, splitNarrationHeight: 300,
        minimumNarrationLineHeight: 24, minimumDemoHeight: 180,
        preferredDemoHeight: 300, stackedFooterHeight: 106
    ))
    #expect(narrationOnly.scrollMode == .narration)
    #expect(narrationOnly.stage.height == 180)

    let body = FirstRunModalLayout.solve(.init(
        width: 320, height: 180, leadingMargin: 16, trailingMargin: 16,
        stackedNarrationHeight: 300, splitNarrationHeight: 300,
        minimumNarrationLineHeight: 24, minimumDemoHeight: 180,
        preferredDemoHeight: 300, stackedFooterHeight: 106
    ))
    #expect(body.scrollMode == .body)
    #expect(body.footer.height + body.stage.height <= 180)
}

@Test func modalLayoutKeepsWideShortBodiesSplitWhenOnlyTheNarrationOverflows() {
    // SE landscape: the longest guide narration is taller than the split slot.
    let plan = FirstRunModalLayout.solve(.init(
        width: 667, height: 310, leadingMargin: 24, trailingMargin: 24,
        stackedNarrationHeight: 160, splitNarrationHeight: 260,
        minimumNarrationLineHeight: 22, minimumDemoHeight: 180,
        preferredDemoHeight: 300, stackedFooterHeight: 106
    ))
    #expect(plan.arrangement == .split)
    #expect(plan.scrollMode == .narration)
    #expect(plan.stage.height >= 180)
    #expect(plan.narration.height == plan.stage.height)
    #expect(plan.footer.y + plan.footer.height <= 310)
}

@Test func modalLayoutNarrowsTheSplitDemoBeforeTheNarrationScrolls() {
    // SE landscape: the narration fits only when the demo gives up its spare width.
    func plan(narrow: Double?) -> FirstRunModalLayout {
        FirstRunModalLayout.solve(.init(
            width: 667, height: 310, leadingMargin: 24, trailingMargin: 24,
            stackedNarrationHeight: 160, splitNarrationHeight: 260,
            narrowSplitNarrationHeight: narrow,
            minimumNarrationLineHeight: 22, minimumDemoHeight: 180, minimumDemoWidth: 250,
            preferredDemoHeight: 300, stackedFooterHeight: 106
        ))
    }
    let narrowed = plan(narrow: 200)
    #expect(narrowed.arrangement == .split)
    #expect(narrowed.scrollMode == .none)
    #expect(narrowed.stage.width == 250)
    #expect(narrowed.narration.x == narrowed.stage.x + 250 + 16)
    // Still too tall when narrowed: keep the default split and scroll the narration.
    let scrolling = plan(narrow: 240)
    #expect(scrolling.scrollMode == .narration)
    #expect(scrolling.stage.width > 250)
}

@Test func accessibilityOverflowPrefersFullWidthBodyScroll() {
    let ipadAX5 = FirstRunModalLayout.solve(.init(
        width: 520, height: 616, leadingMargin: 24, trailingMargin: 24,
        stackedNarrationHeight: 520, splitNarrationHeight: 960,
        minimumNarrationLineHeight: 62, minimumDemoHeight: 180,
        preferredDemoHeight: 300, stackedFooterHeight: 66,
        preferBodyScrollOnOverflow: true
    ))
    #expect(ipadAX5.arrangement == .stacked)
    #expect(ipadAX5.scrollMode == .body)

    let phoneAX5 = FirstRunModalLayout.solve(.init(
        width: 375, height: 550, leadingMargin: 24, trailingMargin: 24,
        stackedNarrationHeight: 680, splitNarrationHeight: 900,
        minimumNarrationLineHeight: 62, minimumDemoHeight: 180,
        preferredDemoHeight: 300, stackedFooterHeight: 66,
        preferBodyScrollOnOverflow: true
    ))
    #expect(phoneAX5.arrangement == .stacked)
    #expect(phoneAX5.scrollMode == .body)
}

@Test func decorativeDemoFitUsesUniformScaleWithoutCropping() {
    let scale = FirstRunDemoFit.scale(
        availableWidth: 240, availableHeight: 180, designWidth: 480, designHeight: 240
    )
    #expect(scale == 0.5)
    let rect = FirstRunDemoFit.fittedRect(
        availableWidth: 240, availableHeight: 180, designWidth: 480, designHeight: 240
    )
    #expect(rect.x == 0 && rect.y == 30 && rect.width == 240 && rect.height == 120)
    #expect(FirstRunDemoFit.scale(
        availableWidth: 600, availableHeight: 500, designWidth: 480, designHeight: 240
    ) == 1)
}

@Test func pagerStateDropsBusyInputAndSettlesDismissalOnce() {
    var state = FirstRunPagerState(count: 3)
    let openingRequest = state.requestPage(1)
    let opened = state.finishOpening()
    let openedTwice = state.finishOpening()
    let accepted = state.requestPage(1)
    let busyRequest = state.requestPage(2)
    let interrupted = state.beginTracking()
    let committed = state.settle(at: 7)
    let outOfRange = state.requestPage(3)
    let samePage = state.requestPage(2)
    #expect(!openingRequest && opened && accepted && !busyRequest)
    #expect(!openedTwice && interrupted && committed == 2)
    #expect(!outOfRange && !samePage && state.index == 2)
    let dismissed = state.dismiss()
    let dismissedAgain = state.dismiss()
    let requestWhileDismissing = state.requestPage(1)
    #expect(dismissed && !dismissedAgain && !requestWhileDismissing)

    var single = FirstRunPagerState(count: 1)
    let openedSingle = single.finishOpening()
    let singleForward = single.requestPage(1)
    #expect(openedSingle && !singleForward)
}

}
