import Testing
@testable import FestivalCore

@Suite("In-place refresh policy")
struct InPlaceRefreshPolicyTests {
    @Test func motionAndAnchorPolicy() {
        let motion = InPlaceRefreshMotion.resolve(reason: .backgroundSync, hasLoadedContent: true,
            reduceMotion: false, stillBackground: false, keepFades: false, fadeInEnabled: true)
        #expect(motion.animatesDifferences)
        #expect(motion.crossfadeDuration == 0.20)
        #expect(motion.layoutDuration == 0.28)
        #expect(motion.preservesScrollAnchor)
        #expect(motion.suppressesEntranceStagger)
        #expect(!motion.showsFullPageLoadingGate)
        let suppressed = InPlaceRefreshMotion.resolve(reason: .pullToRefresh, hasLoadedContent: true,
            reduceMotion: true, stillBackground: true, keepFades: true, fadeInEnabled: true)
        #expect(!suppressed.animatesDifferences && suppressed.preservesScrollAnchor)
        #expect(InPlaceRefreshMotion.resolve(reason: .initialLoad, hasLoadedContent: false, reduceMotion: false,
            stillBackground: false, keepFades: false, fadeInEnabled: true).showsFullPageLoadingGate)
    }

    @Test func logicalAnchorAndStructuralThreshold() {
        let below = InPlaceDiffPlan(old: ["a", "b", "c"], new: ["a", "b", "x", "c"],
            visible: ["b", "c"], anchor: "b", reconfigured: ["c"])
        #expect(below.animatesStructure)
        #expect(below.survivingAnchor == "b")
        #expect(below.reconfigured == ["c"])
        let above = InPlaceDiffPlan(old: ["a", "b", "c"], new: ["x", "a", "b", "c"],
            visible: ["b", "c"], anchor: "b", reconfigured: [])
        #expect(!above.animatesStructure)
        let removed = InPlaceDiffPlan(old: ["a", "b", "c"], new: ["a", "c"],
            visible: ["b", "c"], anchor: "b", reconfigured: [])
        #expect(removed.survivingAnchor == "c")
        #expect(removed.clampedTargetOffset(capturedViewportY: 10, currentViewportY: 13, currentOffset: 20,
            minOffset: 0, maxOffset: 100, wasAtTop: false) == 23)
        #expect(removed.clampedTargetOffset(capturedViewportY: 10, currentViewportY: 13, currentOffset: 20,
            minOffset: 0, maxOffset: 100, wasAtTop: true) == 0)
    }

    @Test func tokensRetainDomainOrderAndGateBackground() {
        #expect(SyncRefreshToken(values: [2, 1]) != SyncRefreshToken(values: [1, 2]))
        var gate = ReappearanceLoadGate<String>()
        gate.markLoaded("a")
        #expect(!gate.needsLoad(for: "b", kind: .background))
        #expect(gate.needsLoad(for: "b", kind: .userIntent))
    }
}
