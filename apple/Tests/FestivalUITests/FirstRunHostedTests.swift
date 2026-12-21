#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Carousel slide/page states

/// The gated third slide is excluded by `FirstRunSlideEvaluator` when Shop highlighting
/// is off, leaving only the two always-visible slides — the `gated` control state.
@Test func gatedSlideIsExcludedFromTheUnseenListWhenItsGateFails() {
    let slides = [
        FirstRunSlide(id: "a", version: 1, title: "A", description: "A.", gate: .always),
        FirstRunSlide(id: "b", version: 1, title: "B", description: "B.", gate: .shopHighlightEnabled),
    ]
    let context = FirstRunGateContext(shopHighlightEnabled: false)
    let unseen = FirstRunSlideEvaluator.unseenSlides(
        slides, context: context, seen: [:]
    )
    #expect(unseen.map(\.id) == ["a"])
}

/// The UIKit pager additions do not alter macOS's existing control values.
@Test func macCarouselControlsRemainBackwardCompatible() {
    let first = FirstRunControls.forPage(0, of: 3)
    let last = FirstRunControls.forPage(2, of: 3)
    #expect(first.primaryTitle == "Next" && !first.primaryFinishes && !first.showsBack)
    #expect(last.primaryTitle == "Done" && last.primaryFinishes && last.showsBack)
    #expect(!first.canGoBack && first.canGoForward && !first.isLast)
    #expect(last.canGoBack && !last.canGoForward && last.isLast)
}

/// Replaying via Settings ignores both seen-state and gates (`allSlides`), the
/// `replay-all` control state.
@Test func replayShowsEveryDeclaredSlideRegardlessOfGateOrSeenState() {
    let slides = [
        FirstRunSlide(id: "a", version: 1, title: "A", description: "A.", gate: .always),
        FirstRunSlide(id: "b", version: 1, title: "B", description: "B.", gate: .hasPlayer),
    ]
    #expect(FirstRunSlideEvaluator.allSlides(slides).map(\.id) == ["a", "b"])
}

#endif
