import Foundation
import Testing
@testable import FestivalCore

@Suite("FirstRunRankingsFit")
struct FirstRunRankingsFitTests {
    @Test("Overview keeps the heading with every complete sample")
    func overviewFit() {
        let full = FirstRunRankingsFit.solve(
            availableHeight: 288, headerHeight: 38, rowHeights: Array(repeating: 48, count: 8)
        )
        #expect(full == .init(showsHeader: true, rowCount: 5, requiredHeight: 288))

        let incomplete = FirstRunRankingsFit.solve(
            availableHeight: 48, headerHeight: 38, rowHeights: [48]
        )
        #expect(incomplete == .init(showsHeader: false, rowCount: 0, requiredHeight: 0))
        #expect(FirstRunRankingsFit.solve(
            availableHeight: 47, headerHeight: 38, rowHeights: [48]
        ).rowCount == 0)
    }

    @Test("Overview rounds row requirements up and stage capacity down")
    func overviewPixelRounding() {
        #expect(FirstRunRankingsFit.solve(
            availableHeight: 93.24, headerHeight: 38.01, rowHeights: [48.01], displayScale: 2
        ) == .init(showsHeader: true, rowCount: 1, requiredHeight: 93))
        let compact = FirstRunRankingsFit.solve(
            availableHeight: 92.99, headerHeight: 38.01, rowHeights: [48.01], displayScale: 2
        )
        #expect(!compact.showsHeader)
        #expect(compact.rowCount == 0)
        #expect(compact.requiredHeight == 0)
        #expect(FirstRunRankingsFit.solve(
            availableHeight: 47.99, headerHeight: 38.01, rowHeights: [48.01], displayScale: 2
        ).rowCount == 0)
    }
}

@Suite("FirstRunRankWindow")
struct FirstRunRankWindowTests {
    @Test("Large row boundaries centre on the player with the odd row above")
    func largeBoundaries() {
        let rows = Array(repeating: 48.0, count: 7)
        let expected: [(Double, Int, Int, Int)] = [
            (115, 0, 0, 0), (116, 0, 0, 1), (164, 0, 0, 1), (165, 1, 0, 2),
            (213, 1, 0, 2), (214, 1, 1, 3), (262, 1, 1, 3), (263, 2, 1, 4),
            (311, 2, 1, 4), (312, 2, 2, 5), (360, 2, 2, 5), (361, 3, 2, 6),
            (409, 3, 2, 6), (410, 3, 3, 7), (1_000, 3, 3, 7),
        ]
        for (height, above, below, count) in expected {
            let result = FirstRunRankWindow.fit(
                stageHeight: height, rowHeights: rows, hairline: 1, actionBlock: 68
            )
            if count == 0 {
                #expect(result == nil)
            } else {
                #expect(result?.above == above)
                #expect(result?.below == below)
                #expect(result?.count == count)
            }
        }
    }

    @Test("Unequal measured heights decide the largest window")
    func measuredHeights() {
        let result = FirstRunRankWindow.fit(
            stageHeight: 214,
            rowHeights: [100, 48, 48, 48, 48, 48, 48],
            hairline: 1,
            actionBlock: 68
        )
        #expect(result?.above == 1)
        #expect(result?.below == 1)
    }
}

@Suite("FirstRunRankByFit")
struct FirstRunRankByFitTests {
    @Test("Rank By uses the hint tier, then measured row prefixes")
    func tiers() {
        let rows = Array(repeating: 44.0, count: 4)
        let expectations: [(Double, Bool, Int)] = [
            (228, true, 4), (227, false, 4), (206, false, 4), (205, false, 3),
            (162, false, 3), (161, false, 2), (118, false, 2), (117, false, 1),
            (74, false, 1), (73, false, 0),
        ]
        for (height, hint, count) in expectations {
            let result = FirstRunRankByFit.solve(
                availableHeight: height, headingHeight: 22, hintHeight: 20, rowHeights: rows
            )
            #expect(result.showsHint == hint)
            #expect(result.rowCount == count)
        }
    }

    @Test("Rank By travel is pixel aligned and never changes the tier")
    func travel() {
        let result = FirstRunRankByFit.solve(
            availableHeight: 241, headingHeight: 22, hintHeight: 20,
            rowHeights: Array(repeating: 44.0, count: 4), displayScale: 2
        )
        #expect(result.isFull)
        #expect(result.requiredHeight == 228)
        #expect(result.travel == 6.5)

        let wrapped = FirstRunRankByFit.solve(
            availableHeight: 228, headingHeight: 22, hintHeight: 20,
            rowHeights: [44, 72, 44, 44]
        )
        #expect(!wrapped.isFull)
        #expect(wrapped.rowCount == 3)

        let thirdScale = FirstRunRankByFit.solve(
            availableHeight: 228.32, headingHeight: 22, hintHeight: 20,
            rowHeights: Array(repeating: 44.0, count: 4), displayScale: 3
        )
        #expect(thirdScale.isFull)
        #expect(thirdScale.travel == 0)
    }
}

@Suite("FirstRunRankByRotation")
struct FirstRunRankByRotationTests {
    @Test("The visible metrics rotate every five seconds and wrap")
    func intervalAndWrap() {
        var rotation = FirstRunRankByRotation()
        #expect(rotation.visibleSelection == .adjusted)
        var changed = rotation.advance(nowMilliseconds: 4_999)
        #expect(!changed)
        changed = rotation.advance(nowMilliseconds: 5_000)
        #expect(changed)
        #expect(rotation.visibleSelection == .weighted)
        changed = rotation.advance(nowMilliseconds: 10_000)
        #expect(changed)
        #expect(rotation.visibleSelection == .fcrate)
        changed = rotation.advance(nowMilliseconds: 15_000)
        #expect(changed)
        #expect(rotation.visibleSelection == .maxscore)
        changed = rotation.advance(nowMilliseconds: 20_000)
        #expect(changed)
        #expect(rotation.visibleSelection == .adjusted)
    }

    @Test("Trimming preserves the logical selection and rearming follows visible count")
    func trimAndExpand() {
        var rotation = FirstRunRankByRotation(nowMilliseconds: 100)
        var accepted = rotation.select(.maxscore, nowMilliseconds: 1_000)
        #expect(accepted)
        #expect(rotation.nextTickMilliseconds == 6_000)
        accepted = rotation.setVisibleCount(3, nowMilliseconds: 2_000)
        #expect(accepted)
        #expect(rotation.logicalSelection == .maxscore)
        #expect(rotation.visibleSelection == .adjusted)
        #expect(rotation.nextTickMilliseconds == 7_000)
        accepted = rotation.setVisibleCount(3, nowMilliseconds: 3_000)
        #expect(!accepted)
        #expect(rotation.nextTickMilliseconds == 7_000)
        accepted = rotation.setVisibleCount(4, nowMilliseconds: 4_000)
        #expect(accepted)
        #expect(rotation.visibleSelection == .maxscore)
        #expect(rotation.nextTickMilliseconds == 9_000)
    }

    @Test("A three-row trim wraps after FC Rate without touching the hidden metric")
    func threeRowWrap() {
        var rotation = FirstRunRankByRotation(visibleCount: 3)
        _ = rotation.advance(nowMilliseconds: 5_000)
        _ = rotation.advance(nowMilliseconds: 10_000)
        #expect(rotation.visibleSelection == .fcrate)
        let changed = rotation.advance(nowMilliseconds: 15_000)
        #expect(changed)
        #expect(rotation.visibleSelection == .adjusted)
        #expect(FirstRunRankByRotation().logicalSelection == .adjusted)
    }

    @Test("First-run Leaderboards use the canonical View All copy")
    func viewAllCopy() {
        #expect(ViewAllCta.viewAllRankings == "View All Rankings")
        #expect(ViewAllCta.viewFullLeaderboard == "View Full Leaderboard")
        #expect(RankingsCountText.viewAllRankings(totalAccounts: 0)
            == ViewAllCta.viewAllRankings)
    }

    @Test("A hold has no catch-up and a single visible row never schedules")
    func holdsAndSingleRow() {
        var rotation = FirstRunRankByRotation()
        rotation.hold()
        #expect(rotation.nextTickMilliseconds == nil)
        let changedWhileHeld = rotation.advance(nowMilliseconds: 20_000)
        #expect(!changedWhileHeld)
        rotation.resume(nowMilliseconds: 20_000)
        #expect(rotation.nextTickMilliseconds == 25_000)

        var single = FirstRunRankByRotation(visibleCount: 1)
        #expect(single.nextTickMilliseconds == nil)
        let changedSingle = single.advance(nowMilliseconds: 5_000)
        #expect(!changedSingle)
    }
}
