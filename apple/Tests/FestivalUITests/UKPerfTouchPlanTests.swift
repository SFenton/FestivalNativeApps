#if FST_PERF_TOUCH_DRIVER
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

/// Offline coverage for the perf-only plan parser and per-frame velocity interpolation.
struct UKPerfTouchPlanTests {
    @Test func perfCatalogueRouteIsStableAcrossServiceRowOrder() throws {
        let songs = try JSONDecoder().decode([Song].self, from: Data(
            """
            [
              {"songId":"z-song","title":"Later","artist":"Fixture","difficulty":{"guitar":4}},
              {"songId":"0-unavailable","title":"Uncharted","artist":"Fixture"},
              {"songId":"a-song","title":"Earlier","artist":"Fixture","difficulty":{"guitar":3}}
            ]
            """.utf8
        ))

        #expect(UKPerfTouchPageDefaults.catalogueSong(in: songs)?.songId == "a-song")
        #expect(UKPerfTouchPageDefaults.catalogueSong(in: Array(songs.reversed()))?.songId == "a-song")
    }

    @Test @MainActor func perfSearchUsesAValidSongOnlyQueryWithoutNetworkReads() {
        let model = GlobalSearchModel()
        model.ukPerfPopulateSongSearch()

        #expect(GlobalSearch.effectiveQuery(model.query) == UKPerfTouchPageDefaults.searchQuery)
        #expect(model.scope == .songs)
        #expect(!model.ukPerfUsesNetworkSearch)
    }

    @Test func transitionPlansSeparateActionsFromGestures() throws {
        let sheet = try UKPerfTouchPlan.decode(Data(
            """
            {
              "workload": "sheet-cycle",
              "action_count": 10,
              "settle_duration": 0.35
            }
            """.utf8
        ))
        #expect(sheet.workload == .sheetCycle)
        #expect(sheet.actionCount == 10 && sheet.gestures.isEmpty)
        #expect(sheet.settleDuration == 0.35)
        #expect(sheet.workload.transitionWindowsPerAction == 2)

        let toggle = try UKPerfTouchPlan.decode(Data(
            """
            {
              "workload": "toggle-cycle",
              "action_count": 48,
              "control": "fst.songs.sort.direction.descending"
            }
            """.utf8
        ))
        #expect(toggle.control == "fst.songs.sort.direction.descending")
        #expect(toggle.actionCount == 48)
        #expect(toggle.workload.transitionWindowsPerAction == 1)

        let subpage = try UKPerfTouchPlan.decode(Data(
            """
            {
              "workload": "subpage-cycle",
              "action_count": 10,
              "settle_duration": 0.35
            }
            """.utf8
        ))
        #expect(subpage.workload == .subpageCycle)
        #expect(subpage.actionCount == 10 && subpage.gestures.isEmpty)
        #expect(subpage.control == nil)
        #expect(subpage.workload.transitionWindowsPerAction == 2)

        #expect(throws: DecodingError.self) {
            try UKPerfTouchPlan.decode(Data(
                """
                {"workload":"toggle-cycle","action_count":12}
                """.utf8
            ))
        }
    }

    @Test func pairedToggleSelectsTheNextUnselectedControl() {
        #expect(UKPerfTouchTogglePolicy.nextIndex(selected: [false]) == 0)
        #expect(UKPerfTouchTogglePolicy.nextIndex(selected: [true, false]) == 1)
        #expect(UKPerfTouchTogglePolicy.nextIndex(selected: [false, true]) == 0)
        #expect(UKPerfTouchTogglePolicy.nextIndex(selected: [true, true]) == 0)
    }

    #if os(iOS)
    @Test @MainActor func perfRegistryExposesTheFourAdditionalPages() throws {
        let registry = Dictionary(uniqueKeysWithValues: UKPerfTouchPage.all.map { ($0.name, $0) })

        #expect(registry["song-leaderboard"]?.scrollIdentifier == "fst.song-leaderboard.rows")
        #expect(registry["settings"]?.scrollIdentifier == "fst.settings.page.scroll")
        #expect(registry["song-detail"]?.scrollIdentifier == "fst.song-detail.scroll")
        let search = try #require(registry["search"])
        let globalSearch = try #require(registry["global-search"])
        #expect(search.observedPage == .globalSearch && globalSearch.observedPage == .globalSearch)
        #expect(search.scrollIdentifier == nil && globalSearch.scrollIdentifier == nil)
        #expect(search.primesSelfSizingRange && globalSearch.primesSelfSizingRange)
        #expect(registry["song-leaderboard"]?.primesSelfSizingRange == true)
        let notifications = try #require(registry["notifications"])
        #expect(!notifications.primesSelfSizingRange)
        #expect(
            registry.values
                .filter(\.primesSelfSizingRange)
                .map(\.name)
                .sorted() == ["global-search", "search", "song-leaderboard"]
        )
        #expect(registry["songs-filter"]?.observedPage == .songsFilter)
        #expect(registry["songs-sort"]?.observedPage == .songsSort)
        #expect(registry["suggestions-filter"]?.observedPage == .suggestionsFilter)
        #expect(registry["songs"]?.reportsDefaultSizeSheetFit == false)
        #expect(registry["songs-filter"]?.reportsDefaultSizeSheetFit == true)
        #expect(registry["songs-filter"]?.scrollIdentifier == "fst.songs.filter.form")
        #expect(registry["songs-sort"]?.scrollIdentifier == "fst.songs.sort.form")
        #expect(registry["suggestions-filter"]?.scrollIdentifier == "fst.suggestions.filter.form")

        let year = try #require(UKPerfTouchPage.named("songs-filter-sub:year"))
        #expect(year.name == "songs-filter-sub:year")
        #expect(year.observedPage == .songsFilterSub)
        #expect(year.scrollIdentifier == "fst.songs.filter.form")
        #expect(year.reportsDefaultSizeSheetFit)
        if case let .sheet(.songsFilterSubpage(identifier)) = year.destination {
            #expect(identifier == "year")
        } else {
            Issue.record("Songs Filter sub-page did not resolve to a dynamic sheet destination")
        }
        #expect(UKPerfTouchPage.named("songs-filter-sub") == nil)
        #expect(UKPerfTouchPage.named("songs-filter-sub:unknown") == nil)
    }

    @Test func displayConditionReceiptIncludesRateAndDuoPose() throws {
        let condition = UKPerfTouchCondition(
            thermal: 0, lowPower: false,
            maximumFramesPerSecond: 120, duoPose: "unfolded"
        )
        let value = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(condition)
        ) as? [String: Any]
        #expect(value?["maximum_frames_per_second"] as? Int == 120)
        #expect(value?["duo_pose"] as? String == "unfolded")
    }
    #endif

    @Test func selfSizingRangePrimingRequiresTwoStablePassesAndStopsAtTen() {
        var changing = UKPerfTouchRangePrimePolicy(maximumOffset: 591)
        let firstPass = changing.isComplete(after: 700)
        let stablePassOne = changing.isComplete(after: 700.25)
        let stablePassTwo = changing.isComplete(after: 700.5)
        #expect(!firstPass)
        #expect(!stablePassOne)
        #expect(stablePassTwo)

        var capped = UKPerfTouchRangePrimePolicy(maximumOffset: 0)
        for maximum in stride(from: 1.0, through: 9.0, by: 1) {
            let complete = capped.isComplete(after: maximum)
            #expect(!complete)
        }
        let cappedAtTen = capped.isComplete(after: 10)
        #expect(cappedAtTen)
        #expect(capped.passCount == UKPerfTouchRangePrimePolicy.maximumPasses)
    }

    @Test func resetWaitRequiresRestingWithoutActiveTouchMotion() {
        #expect(UKPerfTouchScrollRest.isSatisfied(
            offset: 100,
            minimumOffset: 0,
            maximumOffset: 200,
            isTracking: false,
            isDragging: false,
            isDecelerating: false
        ))
        for blocked in [(true, false, false), (false, true, false), (false, false, true)] {
            #expect(!UKPerfTouchScrollRest.isSatisfied(
                offset: 100,
                minimumOffset: 0,
                maximumOffset: 200,
                isTracking: blocked.0,
                isDragging: blocked.1,
                isDecelerating: blocked.2
            ))
        }
    }

    @Test func resetWaitAcceptsStableFiniteBoundaryOffsetsAndRejectsInvalidBounds() {
        #expect(UKPerfTouchScrollRest.isSatisfied(
            offset: 0,
            minimumOffset: 0,
            maximumOffset: 200,
            isTracking: false,
            isDragging: false,
            isDecelerating: false
        ))
        #expect(UKPerfTouchScrollRest.isSatisfied(
            offset: -0.1,
            minimumOffset: 0,
            maximumOffset: 200,
            isTracking: false,
            isDragging: false,
            isDecelerating: false
        ))
        #expect(UKPerfTouchScrollRest.isSatisfied(
            offset: 200.1,
            minimumOffset: 0,
            maximumOffset: 200,
            isTracking: false,
            isDragging: false,
            isDecelerating: false
        ))
        #expect(!UKPerfTouchScrollRest.isSatisfied(
            offset: 100,
            minimumOffset: 200,
            maximumOffset: 0,
            isTracking: false,
            isDragging: false,
            isDecelerating: false
        ))
    }

    @Test func resetWaitRequiresOneAdditionalRestingDisplayFrame() {
        var rest = UKPerfTouchScrollRest()
        func observe(_ offset: Double, decelerating: Bool) -> Bool {
            rest.observe(
                offset: offset,
                minimumOffset: 0,
                maximumOffset: 200,
                isTracking: false,
                isDragging: false,
                isDecelerating: decelerating
            )
        }

        #expect(!observe(100, decelerating: true))
        #expect(!observe(100, decelerating: false))
        #expect(observe(100, decelerating: false))
        #expect(!observe(-1, decelerating: false))
        #expect(!observe(100, decelerating: false))
        #expect(observe(100, decelerating: false))

        var signaled = UKPerfTouchScrollRest()
        let signalCompleted = signaled.observe(
            offset: 200.1,
            minimumOffset: 0,
            maximumOffset: 200,
            isTracking: false,
            isDragging: false,
            isDecelerating: true,
            settledSignal: true
        )
        #expect(signalCompleted)

        var moving = UKPerfTouchScrollRest()
        func observeMoving(_ offset: Double) -> Bool {
            moving.observe(
                offset: offset,
                minimumOffset: 0,
                maximumOffset: 200,
                isTracking: false,
                isDragging: false,
                isDecelerating: false
            )
        }
        #expect(!observeMoving(100))
        #expect(!observeMoving(101))
        #expect(observeMoving(101))
    }

    @Test func resetWaitCompletesWhenBoundaryCoastBecomesStable() {
        var rest = UKPerfTouchScrollRest()
        let decelerating = rest.observe(
            offset: 200.2,
            minimumOffset: 0,
            maximumOffset: 200,
            isTracking: false,
            isDragging: false,
            isDecelerating: true
        )
        let firstStable = rest.observe(
            offset: 200.2,
            minimumOffset: 0,
            maximumOffset: 200,
            isTracking: false,
            isDragging: false,
            isDecelerating: false
        )
        let secondStable = rest.observe(
            offset: 200.4,
            minimumOffset: 0,
            maximumOffset: 200,
            isTracking: false,
            isDragging: false,
            isDecelerating: false
        )
        #expect(!decelerating)
        #expect(!firstStable)
        #expect(secondStable)
    }

    @Test func resetWaitRecognizesDirectionalBoundaryContact() {
        #expect(UKPerfTouchScrollRest.reachedBoundary(
            offset: 200.1,
            minimumOffset: 0,
            maximumOffset: 200,
            direction: .forward,
            isMoving: true
        ))
        #expect(UKPerfTouchScrollRest.reachedBoundary(
            offset: -0.1,
            minimumOffset: 0,
            maximumOffset: 200,
            direction: .reverse,
            isMoving: true
        ))
        #expect(!UKPerfTouchScrollRest.reachedBoundary(
            offset: 199,
            minimumOffset: 0,
            maximumOffset: 200,
            direction: .forward,
            isMoving: true
        ))
        #expect(!UKPerfTouchScrollRest.reachedBoundary(
            offset: 200,
            minimumOffset: 0,
            maximumOffset: 200,
            direction: .forward,
            isMoving: false
        ))
    }

    @Test func resetWaitAllowsFullNativeCoastWithinBoundedTimeout() {
        let started = 10.0
        #expect(UKPerfTouchScrollSettlePolicy.timeout == 3)

        let settled = UKPerfTouchScrollSettlePolicy.outcome(
            startedAt: started,
            settledAt: started,
            finishedAt: started
        )
        #expect(settled == .init(waitedMilliseconds: 0, timedOut: false))

        let finitePageCoast = UKPerfTouchScrollSettlePolicy.outcome(
            startedAt: started,
            settledAt: 12.03,
            finishedAt: 12.04
        )
        #expect(finitePageCoast == .init(waitedMilliseconds: 2_040, timedOut: false))

        let timedOut = UKPerfTouchScrollSettlePolicy.outcome(
            startedAt: started,
            settledAt: nil,
            finishedAt: 13.01
        )
        #expect(timedOut == .init(waitedMilliseconds: 3_010, timedOut: true))

        let lateFrame = UKPerfTouchScrollSettlePolicy.outcome(
            startedAt: started,
            settledAt: 13.01,
            finishedAt: 13.01
        )
        #expect(lateFrame.timedOut)
    }

    @Test func pageReadinessRequiresPresentationTargetLayoutContentAndRange() {
        var policy = UKPerfTouchReadinessPolicy(allowsNonScrollable: false)
        let missing = UKPerfTouchReadinessPolicy.State(
            presentationComplete: false,
            targetInWindow: false,
            targetIsTopmost: false,
            targetLaidOut: false,
            firstContentPresent: false,
            scrollable: false
        )
        #expect(policy.observe(missing) == .waiting(.presentation))

        let present = UKPerfTouchReadinessPolicy.State(
            presentationComplete: true,
            targetInWindow: false,
            targetIsTopmost: false,
            targetLaidOut: false,
            firstContentPresent: false,
            scrollable: false
        )
        #expect(policy.observe(present) == .waiting(.target))

        let loaded = UKPerfTouchReadinessPolicy.State(
            presentationComplete: true,
            targetInWindow: true,
            targetIsTopmost: true,
            targetLaidOut: true,
            firstContentPresent: true,
            scrollable: true
        )
        #expect(policy.observe(loaded) == .waiting(.stable))
        #expect(policy.observe(loaded) == .ready(scrollable: true))

        var fittingNonSheet = UKPerfTouchReadinessPolicy(
            allowsNonScrollable: false
        )
        let populatedWithoutRange = UKPerfTouchReadinessPolicy.State(
            presentationComplete: true,
            targetInWindow: true,
            targetIsTopmost: true,
            targetLaidOut: true,
            firstContentPresent: true,
            scrollable: false
        )
        #expect(
            fittingNonSheet.observe(populatedWithoutRange) == .waiting(.range)
        )
        #expect(
            fittingNonSheet.observe(populatedWithoutRange) == .waiting(.range)
        )
    }

    @Test func transitionReadinessDocumentsANonScrollablePopulatedOutcome() {
        var policy = UKPerfTouchReadinessPolicy(allowsNonScrollable: true)
        let state = UKPerfTouchReadinessPolicy.State(
            presentationComplete: true,
            targetInWindow: true,
            targetIsTopmost: true,
            targetLaidOut: true,
            firstContentPresent: true,
            scrollable: false
        )

        for _ in 1..<UKPerfTouchReadinessPolicy.requiredNonScrollableStablePasses {
            #expect(policy.observe(state) == .waiting(.stable))
        }
        #expect(policy.observe(state) == .ready(scrollable: false))
    }

    @Test func pageReadinessTimeoutIsNamedAndBounded() {
        #expect(UKPerfTouchReadinessPolicy.timeout == 45)
        #expect(!UKPerfTouchReadinessPolicy.timedOut(
            startedAt: 100,
            now: 144.999
        ))
        #expect(UKPerfTouchReadinessPolicy.timedOut(
            startedAt: 100,
            now: 145
        ))
        #expect(
            UKPerfTouchReadinessPolicy.Stage.content.name == "content"
        )
    }

    @Test func flickPlanDefaultsToConstantReleaseAndInterpolatesEveryFrame() throws {
        let plan = try UKPerfTouchPlan.decode(Data(
            """
            {
              "workload": "flicks",
              "gestures": [{
                "direction": "forward",
                "start_y": 0.92,
                "end_y": 0.12,
                "velocity": 700,
                "press_duration": 0.05,
                "hold_duration": 0
              }]
            }
            """.utf8
        ))
        let gesture = try #require(plan.gestures.first)
        #expect(plan.dwellDuration == 0)
        #expect(gesture.velocityProfile == .constant)
        let duration = gesture.movingDuration(distancePoints: 560)
        #expect(abs(duration - 0.8) < 0.000_001)

        let samples = (0...120).map { frame in
            gesture.point(
                from: (100, 700), to: (100, 140),
                elapsed: duration * Double(frame) / 120,
                duration: duration
            )
        }
        #expect(samples.count == 121)
        #expect(samples[0].x == 100 && samples[0].y == 700)
        #expect(samples[120].x == 100 && abs(samples[120].y - 140) < 0.000_001)
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0.1.y < $0.0.y })
        #expect(gesture.velocityProfile.terminalVelocityMultiplier == 1)
    }

    @Test func sustainedDragKeepsAConstantVelocityProfile() throws {
        let plan = try UKPerfTouchPlan.decode(Data(
            """
            {
              "workload": "sustained-drags",
              "gestures": [{
                "direction": "reverse",
                "start_y": 0.1,
                "end_y": 0.9,
                "velocity": 400,
                "press_duration": 0.05,
                "hold_duration": 0.1,
                "horizontal_fraction": 0.6
              }]
            }
            """.utf8
        ))
        let gesture = try #require(plan.gestures.first)
        #expect(gesture.velocityProfile == .constant)
        #expect(gesture.horizontalFraction == 0.6)
        let first = gesture.point(from: (0, 0), to: (0, 80), elapsed: 0.25, duration: 1)
        let last = gesture.point(from: (0, 0), to: (0, 80), elapsed: 0.75, duration: 1)
        #expect(first.y == 20 && last.y == 60)
    }

    @Test func moveStartMarkerIsEmittedOnceAtTheFirstMovingFrame() {
        var policy = UKPerfTouchMoveStartPolicy()
        let stationary = policy.shouldEmit(now: 0.009, moveStarted: 0.01)
        let moving = policy.shouldEmit(now: 0.01, moveStarted: 0.01)
        let repeated = policy.shouldEmit(now: 0.018, moveStarted: 0.01)

        #expect(!stationary)
        #expect(moving)
        #expect(!repeated)
    }

    @Test func parserRejectsDirectionThatDisagreesWithEndpoints() {
        #expect(throws: DecodingError.self) {
            try UKPerfTouchPlan.decode(Data(
                """
                {
                  "workload": "flicks",
                  "gestures": [{
                    "direction": "forward",
                    "start_y": 0.1,
                    "end_y": 0.9,
                    "velocity": 700,
                    "press_duration": 0.05,
                    "hold_duration": 0
                  }]
                }
                """.utf8
            ))
        }
    }

    @Test func explicitFrameProfileAndDurationArePreserved() throws {
        let plan = try UKPerfTouchPlan.decode(Data(
            """
            {
              "workload": "flicks",
              "gestures": [{
                "direction": "forward",
                "start_y": 0.9,
                "end_y": 0.1,
                "velocity": 900,
                "press_duration": 0,
                "hold_duration": 0,
                "duration": 1.5,
                "velocity_profile": "constant"
              }]
            }
            """.utf8
        ))
        let gesture = try #require(plan.gestures.first)
        #expect(gesture.velocityProfile == .constant)
        #expect(gesture.movingDuration(distancePoints: 50) == 1.5)
    }

    @Test func explicitAcceleratingProfileRaisesTheReleaseVelocity() {
        let profile = UKPerfTouchVelocityProfile.acceleratingRelease
        #expect(profile.progress(at: 0) == 0)
        #expect(profile.progress(at: 1) == 1)
        #expect(profile.terminalVelocityMultiplier > 4)
    }

    @Test func deepFlickRangeModelsFastCoast() throws {
        let plan = try UKPerfTouchPlan.decode(Data(
            """
            {
              "workload": "deep-flicks",
              "gestures": [{
                "direction": "forward",
                "start_y": 0.94,
                "end_y": 0.07,
                "velocity": 4500,
                "press_duration": 0.01,
                "hold_duration": 0
              }]
            }
            """.utf8
        ))
        let gesture = try #require(plan.gestures.first)
        let coast = gesture.modeledFastCoastDistance(
            distancePoints: 0.87 * 900,
            decelerationRatePerMillisecond: 0.998
        )

        #expect(abs(coast - 2_097.899_299) < 0.001)
        #expect(plan.workload.reservesModeledCoast)
    }

    @Test func deepRangeUsesExpectedTotalTravelAndAOneViewportFallback() {
        let withEstimate = UKPerfTouchRangePolicy.requiredTravel(
            contactTravel: 681,
            viewportHeight: 783,
            modeledCoastDistance: 2_098
        )
        let withoutEstimate = UKPerfTouchRangePolicy.requiredTravel(
            contactTravel: 681,
            viewportHeight: 783,
            modeledCoastDistance: nil
        )

        #expect(withEstimate == 2_779)
        #expect(withoutEstimate == 1_464)
        #expect(UKPerfTouchRangePolicy.fallbackViewportAllowance == 1)
    }

    @Test func shortFiniteDeepRangeIsExplicitlyUnsupported() {
        #expect(!UKPerfTouchRangePolicy.supportsDeepPlan(
            minimumOffset: -116,
            maximumOffset: 427,
            requiredTravel: 1_296
        ))
        #expect(UKPerfTouchRangePolicy.supportsDeepPlan(
            minimumOffset: -116,
            maximumOffset: 1_180,
            requiredTravel: 1_296
        ))
        #expect(!UKPerfTouchRangePolicy.supportsDeepPlan(
            minimumOffset: 0,
            maximumOffset: 1_000,
            requiredTravel: .nan
        ))
    }

    @Test func deepRangeWaitResetsFinitePagesInBothDirections() {
        #expect(UKPerfTouchRangeWaitPolicy.shouldWait(
            workload: .deepFlicks,
            direction: .forward,
            canExtendContent: true
        ))
        #expect(!UKPerfTouchRangeWaitPolicy.shouldWait(
            workload: .deepFlicks,
            direction: .forward,
            canExtendContent: false
        ))
        #expect(!UKPerfTouchRangeWaitPolicy.shouldWait(
            workload: .deepFlicks,
            direction: .reverse,
            canExtendContent: true
        ))
        #expect(!UKPerfTouchRangeWaitPolicy.shouldWait(
            workload: .flicks,
            direction: .forward,
            canExtendContent: true
        ))
        #expect(UKPerfTouchRangeWaitPolicy.shouldWait(
            workload: .deepDrags,
            direction: .forward,
            canExtendContent: true
        ))
        #expect(UKPerfTouchRangeWaitPolicy.decision(
            needsRange: true,
            workload: .deepFlicks,
            direction: .forward,
            canExtendContent: true
        ) == .waitForContent)
        #expect(UKPerfTouchRangeWaitPolicy.decision(
            needsRange: true,
            workload: .deepFlicks,
            direction: .forward,
            canExtendContent: false
        ) == .resetFinitePage)
        #expect(UKPerfTouchRangeWaitPolicy.decision(
            needsRange: false,
            workload: .deepFlicks,
            direction: .reverse,
            canExtendContent: false
        ) == .none)
        #expect(UKPerfTouchRangeWaitPolicy.decision(
            needsRange: true,
            workload: .deepFlicks,
            direction: .reverse,
            canExtendContent: true
        ) == .resetFinitePage)
        #expect(UKPerfTouchRangePolicy.resetTarget(
            minimumOffset: -70,
            maximumOffset: 2_420,
            direction: .forward
        ) == -70)
        #expect(UKPerfTouchRangePolicy.resetTarget(
            minimumOffset: -70,
            maximumOffset: 2_420,
            direction: .reverse
        ) == 2_420)
    }

    @Test func reverseGestureSeventeenResetsFromSixHundredSixtySixPoints() {
        let remaining = UKPerfTouchRangePolicy.remaining(
            offset: 666,
            minimumOffset: -70,
            maximumOffset: 2_420,
            direction: .reverse
        )
        let required = UKPerfTouchRangePolicy.requiredTravel(
            contactTravel: 681,
            viewportHeight: 783,
            modeledCoastDistance: 2_098
        )

        #expect(remaining == 736)
        #expect(remaining < required)
        #expect(UKPerfTouchRangeWaitPolicy.decision(
            needsRange: remaining < required,
            workload: .deepFlicks,
            direction: .reverse,
            canExtendContent: false
        ) == .resetFinitePage)
    }

    @Test func longPageDoesNotResetInEitherDirection() {
        let required = 2_779.0
        #expect(UKPerfTouchRangePolicy.remaining(
            offset: 4_000,
            minimumOffset: 0,
            maximumOffset: 10_000,
            direction: .forward
        ) > required)
        #expect(UKPerfTouchRangePolicy.remaining(
            offset: 4_000,
            minimumOffset: 0,
            maximumOffset: 10_000,
            direction: .reverse
        ) > required)
        for direction in [UKPerfTouchDirection.forward, .reverse] {
            #expect(UKPerfTouchRangeWaitPolicy.decision(
                needsRange: false,
                workload: .deepFlicks,
                direction: direction,
                canExtendContent: false
            ) == .none)
        }
    }

    @Test func deepFlicksPreserveEighteenChainedContacts() throws {
        let gestures = (0..<18).map { index in
            """
            {
              "direction": "\(index < 14 ? "forward" : "reverse")",
              "start_y": \(index < 14 ? 0.94 : 0.07),
              "end_y": \(index < 14 ? 0.07 : 0.94),
              "velocity": 5000,
              "press_duration": 0.02,
              "hold_duration": 0,
              "gap_after": 0.3
            }
            """
        }.joined(separator: ",")
        let plan = try UKPerfTouchPlan.decode(Data(
            "{\"workload\":\"deep-flicks\",\"gestures\":[\(gestures)]}".utf8
        ))

        #expect(plan.workload == .deepFlicks)
        #expect(plan.gestures.count == 18)
        #expect(plan.gestures.filter { $0.direction == .forward }.count == 14)
        #expect(plan.gestures.filter { $0.direction == .reverse }.count == 4)
        #expect(plan.gestures.allSatisfy { $0.gapAfter == 0.3 })
    }

    @Test func dwellDurationDefaultsToZeroAndRejectsValuesAboveThreeHundredMilliseconds() throws {
        let withDwell = try UKPerfTouchPlan.decode(Data(
            """
            {
              "workload": "flicks",
              "dwell_duration": 0.08,
              "gestures": [{
                "direction": "forward",
                "start_y": 0.9,
                "end_y": 0.1,
                "velocity": 700,
                "press_duration": 0.05,
                "hold_duration": 0
              }]
            }
            """.utf8
        ))
        #expect(abs(withDwell.dwellDuration - 0.08) < 0.000_001)
        #expect(throws: DecodingError.self) {
            try UKPerfTouchPlan.decode(Data(
                """
                {
                  "workload": "flicks",
                  "dwell_duration": 0.301,
                  "gestures": [{
                    "direction": "forward",
                    "start_y": 0.9,
                    "end_y": 0.1,
                    "velocity": 700,
                    "press_duration": 0.05,
                    "hold_duration": 0
                  }]
                }
                """.utf8
            ))
        }
    }

    @Test func deepDragsRejectExcessiveContactGap() {
        #expect(throws: DecodingError.self) {
            try UKPerfTouchPlan.decode(Data(
                """
                {
                  "workload": "deep-drags",
                  "gestures": [{
                    "direction": "forward",
                    "start_y": 0.94,
                    "end_y": 0.07,
                    "velocity": 2000,
                    "press_duration": 0.02,
                    "hold_duration": 0,
                    "gap_after": 0.8
                  }]
                }
                """.utf8
            ))
        }
    }
}
#endif
