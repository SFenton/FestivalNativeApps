import Foundation
import Testing
@testable import FestivalCore

// MARK: - Entrance choreography

/// Every catalogued slide has the web's `contentStaggerCount`, so its text fades in on the
/// web's cadence.
@Test func everyCatalogueSlideHasAWebStaggerCount() {
    for page in FirstRunPageKey.allCases {
        for slide in FirstRunCatalog.slides(for: page) {
            #expect(FirstRunMotion.contentStaggerCounts[slide.id] != nil, "\(slide.id)")
        }
    }
}

/// The web's timing constants: 125 ms cascade steps, 80 ms row and 60 ms tile cascades,
/// 100 ms Rivals detail steps, a 200 ms exit and the shell/entrance values.
@Test func motionConstantsMatchTheWeb() {
    #expect(FirstRunMotion.staggerSeconds == 0.125)
    #expect(FirstRunMotion.rowStaggerSeconds == 0.08)
    #expect(FirstRunMotion.tileStaggerSeconds == 0.06)
    #expect(FirstRunMotion.detailStaggerSeconds == 0.1)
    #expect(FirstRunMotion.exitSeconds == 0.2)
    #expect(FirstRunMotion.entranceSeconds == 0.4)
    #expect(FirstRunMotion.entranceRise == 12)
    #expect(FirstRunMotion.swipeThreshold == 50)
    #expect(FirstRunMotion.dotSeconds == 0.2)
    #expect(FirstRunMotion.activeDotScale == 1.25)
    #expect(FirstRunMotion.presentationSeconds == 0.3)
    #expect(FirstRunMotion.presentationScale == 0.95)
    #expect(FirstRunMotion.presentationRise == 10)
    #expect(FirstRunDemoTiming.barSelectQuickFadeSeconds == 0.15)
    #expect(FirstRunDemoTiming.barSelectSwapDelay == .milliseconds(300))
}

@Test func songInfoCopyKeepsReplayKeysAndTrackAV2Versions() throws {
    let slides = Dictionary(
        uniqueKeysWithValues: FirstRunCatalog.slides(for: .songInfo).map { ($0.id, $0) }
    )
    let paths = try #require(slides["songinfo-paths"])
    #expect(
        paths.description
            == "Tap the Paths button (the map icon) in the toolbar on a song's page to see the optimal score path for any instrument and difficulty. Switch between image and text visualization to see the path differently."
    )
    #expect(paths.version == 3 && paths.contentKey == "songinfo-paths")
    let shop = try #require(slides["songinfo-shop-button"])
    #expect(shop.version == 2 && shop.hashedContent == "songinfo-shop-button")
    #expect(shop.description.contains("a green Item Shop button appears"))
    let new = try #require(slides["songinfo-new-in-shop"])
    #expect(new.version == 3 && new.hashedContent == "songinfo-new-in-shop")
    #expect(new.description.contains("Item Shop button turns gold"))
    let leaving = try #require(slides["songinfo-leaving-tomorrow"])
    #expect(leaving.version == 1 && leaving.hashedContent == "songinfo-leaving-tomorrow")
    #expect(leaving.description.contains("Item Shop button turns red"))
}

/// The title waits for the demo's cascade and the description one step longer.
@Test func slideTextFadesInAfterTheDemoCascade() {
    let topScores = FirstRunMotion.textDelays(slideId: "songinfo-top-scores")
    #expect(topScores.title == 0.75 && topScores.description == 0.875)
    let selectProfile = FirstRunMotion.textDelays(slideId: "statistics-select-profile")
    #expect(selectProfile.title == 0.125 && selectProfile.description == 0.25)
    let switchProfile = FirstRunMotion.textDelays(
        slideId: "statistics-switch-profile"
    )
    #expect(switchProfile.title == 0.125 && switchProfile.description == 0.25)
    let unknown = FirstRunMotion.textDelays(slideId: "not-a-slide")
    #expect(unknown.title == 0 && unknown.description == 0.125)
}

@Test func statisticsSelectionCopyUsesTheSharedReplayKey() throws {
    let slide = try #require(
        FirstRunCatalog.slides(for: .statistics).first {
            $0.id == "statistics-select-profile"
        }
    )
    #expect(
        slide.description
            == "Open a player's profile and tap Select in the toolbar to make it your selected profile and see all of their tracked data."
    )
    #expect(slide.version == 2)
    #expect(slide.hashedContent == "statistics-select-profile")
    let switchSlide = try #require(
        FirstRunCatalog.statistics.first { $0.id == "statistics-switch-profile" }
    )
    #expect(switchSlide.version == 1)
    #expect(switchSlide.hashedContent == "statistics-switch-profile")
}

/// Reduce Motion and the UI-test still override show content at rest.
@Test func entrancesStopUnderReduceMotion() {
    #expect(FirstRunMotion.entranceAnimates(reduceMotion: false, stillBackground: false))
    #expect(!FirstRunMotion.entranceAnimates(reduceMotion: true, stillBackground: false))
    #expect(!FirstRunMotion.entranceAnimates(reduceMotion: false, stillBackground: true))
}

// MARK: - Auto-scroll

/// The glide waits 100 ms, moves 30 pt/s and jumps back to the top at the end.
@Test func autoScrollGlidesAndWraps() {
    #expect(FirstRunAutoScroll.pointsPerSecond == 30 && FirstRunAutoScroll.edgeFade == 36)
    #expect(FirstRunAutoScroll.offset(elapsed: 0.05, maxOffset: 300) == 0)
    #expect(abs(FirstRunAutoScroll.offset(elapsed: 1.1, maxOffset: 300) - 30) < 0.0001)
    #expect(abs(FirstRunAutoScroll.offset(elapsed: 10.1 + 1, maxOffset: 300) - 30) < 0.0001)
    #expect(FirstRunAutoScroll.offset(elapsed: 50, maxOffset: 0) == 0)
    #expect(FirstRunAutoScroll.offset(elapsed: 50, maxOffset: -20) == 0)
}

/// Fades sit only on edges that hide cards (web `fadeBottom`, `fadeBoth`, `fadeTop`).
@Test func autoScrollFadesTheEdgesThatHideCards() {
    typealias Edges = FirstRunAutoScroll.Edges
    #expect(FirstRunAutoScroll.edges(offset: 0, maxOffset: 300) == Edges(top: false, bottom: true))
    #expect(FirstRunAutoScroll.edges(offset: 120, maxOffset: 300) == Edges(top: true, bottom: true))
    #expect(FirstRunAutoScroll.edges(offset: 299.5, maxOffset: 300) == Edges(top: true, bottom: false))
    #expect(FirstRunAutoScroll.edges(offset: 0, maxOffset: 0) == Edges(top: false, bottom: false))
}

/// Display time is time-based at both 60 and 120 Hz, including a late first frame.
@Test func autoScrollAdvancesFromRawDisplayTime() {
    let sixtyHz = FirstRunAutoScroll.advance(
        offset: 12, dt: 1.0 / 60, maxOffset: 300
    )
    let oneTwentyHz = FirstRunAutoScroll.advance(
        offset: 12, dt: 1.0 / 120, maxOffset: 300
    )
    let lateFrame = FirstRunAutoScroll.advance(offset: 12, dt: 0.25, maxOffset: 300)
    #expect(abs(sixtyHz - 12.5) < 0.000_1)
    #expect(abs(oneTwentyHz - 12.25) < 0.000_1)
    #expect(abs(lateFrame - 19.5) < 0.000_1)
}

/// A measured track becomes eligible to glide without waiting for another activation.
@Test func autoScrollPlaybackBecomesEligibleAfterOverflow() {
    let base = InfiniteScrollPlayback(
        isActiveSlide: true, reduceMotion: false, stillBackground: false,
        opaqueCard: false, sceneActive: true, lowData: false, maxOffset: 0
    )
    let measured = InfiniteScrollPlayback(
        isActiveSlide: base.isActiveSlide, reduceMotion: base.reduceMotion,
        stillBackground: base.stillBackground, opaqueCard: base.opaqueCard,
        sceneActive: base.sceneActive, lowData: base.lowData, maxOffset: 240
    )
    #expect(!base.glides)
    #expect(measured.glides)
}

// MARK: - Demo models

/// Demo score rows and percentile bands can be built in code for the real page views.
@Test func demoHistoryAndPercentileModelsBuildInCode() {
    let entry = ScoreHistoryEntry(
        songId: "s", instrument: Instrument.lead.rawValue, newScore: 486_500, newRank: 1,
        accuracy: 1_000_000, isFullCombo: true, stars: 6, changedAt: "2026-09-12T12:00:00Z"
    )
    #expect(entry.newScore == 486_500 && entry.oldScore == nil && entry.scoreAchievedAt == nil)
    #expect(entry.displayDate != nil)
    let bucket = PlayerPercentileBucket(topPercent: 5, count: 12)
    #expect(bucket.id == 5 && bucket.count == 12)
}
