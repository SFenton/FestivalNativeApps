import Foundation
import Testing
@testable import FestivalUI

@Suite("Songs artwork lookahead")
struct SongsArtworkLookaheadTests {
    private let allowed = ArtworkPlaybackPolicy(
        activeScene: true, visiblePage: true, reduceMotion: false,
        disableAnimation: false, reduceTransparency: false, saveData: false,
        lowPower: false, artCount: 1
    )

    @Test func directionFollowsVerticalTravelAndIgnoresStationaryOffsets() {
        #expect(SongsArtworkDirection.changed(from: 10, to: 11) == .forward)
        #expect(SongsArtworkDirection.changed(from: 11, to: 9) == .backward)
        #expect(SongsArtworkDirection.changed(from: 10, to: 10.25) == nil)
    }

    @Test func windowUsesTwoVisibleItemCountsWithoutDeviceConstants() {
        let forward = SongsArtworkLookaheadPlan.make(
            anchor: 10, visibleItemCount: 8, direction: .forward,
            itemCount: 100, active: [], policy: allowed
        )
        #expect(forward.desired == Array(11...26))
        #expect(forward.desired.count == 16)

        let backward = SongsArtworkLookaheadPlan.make(
            anchor: 30, visibleItemCount: 3, direction: .backward,
            itemCount: 100, active: [], policy: allowed
        )
        #expect(backward.desired == Array(stride(from: 29, through: 24, by: -1)))
        #expect(backward.desired.count == 6)
    }

    @Test func movingWindowCancelsRowsThatFallBehindIt() {
        let plan = SongsArtworkLookaheadPlan.make(
            anchor: 9, visibleItemCount: 2, direction: .forward,
            itemCount: 30, active: [6, 7, 8, 9, 10, 11, 12, 13],
            policy: allowed
        )
        #expect(plan.desired == [10, 11, 12, 13])
        #expect(plan.cancel == [6, 7, 8, 9])
    }

    @Test func reversalCancelsTheOldDirectionBeforePlanningTheNewWindow() {
        let plan = SongsArtworkLookaheadPlan.make(
            anchor: 20, visibleItemCount: 3, direction: .backward,
            itemCount: 50, active: [21, 22, 23, 24, 25, 26],
            policy: allowed
        )
        #expect(plan.desired == [19, 18, 17, 16, 15, 14])
        #expect(plan.cancel == [21, 22, 23, 24, 25, 26])
    }

    @Test func snapshotIndexReplacesPathsAndIndexPathsTogether() {
        let old = SongsArtworkLookaheadIndex(entries: [
            .init(indexPath: IndexPath(item: 0, section: 2), artwork: "old"),
            .init(indexPath: IndexPath(item: 1, section: 2), artwork: nil),
        ])
        let replaced = SongsArtworkLookaheadIndex(entries: [
            .init(indexPath: IndexPath(item: 0, section: 0), artwork: "new"),
        ])
        #expect(old.position(for: IndexPath(item: 0, section: 2)) == 0)
        #expect(replaced.position(for: IndexPath(item: 0, section: 2)) == nil)
        #expect(replaced.position(for: IndexPath(item: 0, section: 0)) == 0)
        #expect(replaced.artwork(at: 0) == "new")
        #expect(replaced.artwork(at: 1) == nil)
        let reset = SongsArtworkLookaheadPlan.snapshotChange(active: [0, 1, 4])
        #expect(reset.desired.isEmpty)
        #expect(reset.cancel == [0, 1, 4])
    }

    @Test func blockedResourceAndVisibilityPoliciesCancelAndStartNothing() {
        let active: Set<Int> = [11, 12]
        let blocked = [
            ArtworkPlaybackPolicy(
                activeScene: false, visiblePage: true, reduceMotion: false,
                disableAnimation: false, reduceTransparency: false, saveData: false,
                lowPower: false, artCount: 1
            ),
            ArtworkPlaybackPolicy(
                activeScene: true, visiblePage: false, reduceMotion: false,
                disableAnimation: false, reduceTransparency: false, saveData: false,
                lowPower: false, artCount: 1
            ),
            ArtworkPlaybackPolicy(
                activeScene: true, visiblePage: true, reduceMotion: false,
                disableAnimation: false, reduceTransparency: false, saveData: true,
                lowPower: false, artCount: 1
            ),
        ]
        for policy in blocked {
            let plan = SongsArtworkLookaheadPlan.make(
                anchor: 10, visibleItemCount: 4, direction: .forward,
                itemCount: 30, active: active, policy: policy
            )
            #expect(plan.desired.isEmpty)
            #expect(plan.cancel == [11, 12])
        }
    }
}
