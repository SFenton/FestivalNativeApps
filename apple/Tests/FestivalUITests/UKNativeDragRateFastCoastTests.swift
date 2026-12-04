import Foundation
import Testing
@testable import FestivalUI

@MainActor
@Suite("Native drag-rate fast coast")
struct UKNativeDragRateFastCoastTests {
    @Test("Release tracking must clear before a later contact counts")
    func releaseTrackingLatch() {
        var trackingReleasedSinceRelease = false
        let touching = [true, false, false, true].map { tracking in
            trackingReleasedSinceRelease =
                trackingReleasedSinceRelease || !tracking
            return UKPassiveNativeDragRateFastCoastPolicy.isNewContact(
                tracking: tracking,
                trackingReleasedSinceRelease: trackingReleasedSinceRelease
            )
        }

        #expect(touching == [false, false, false, true])
    }

    @Test("Release remains armed before the new-contact latch drops")
    func releaseOrderingRemainsArmed() {
        for elapsed in [0.0, 0.05] {
            let tracking = true
            let trackingReleasedSinceRelease = false
            #expect(UKPassiveNativeDragRateFastCoastPolicy.disarmReason(
                .init(
                    speedPointsPerSecond: UKPassiveNativeDragRateFastCoastPolicy.minimumSpeed,
                    atBoundary: false,
                    elapsed: elapsed,
                    touching: UKPassiveNativeDragRateFastCoastPolicy.isNewContact(
                        tracking: tracking,
                        trackingReleasedSinceRelease: trackingReleasedSinceRelease
                    )
                )
            ) == nil)
        }
    }

    @Test("A new contact disarms during the coast")
    func newContactDisarms() {
        let context = UKPassiveNativeDragRateFastCoastPolicy.Context(
            speedPointsPerSecond: 1_000,
            atBoundary: false,
            elapsed: 0.2,
            touching: UKPassiveNativeDragRateFastCoastPolicy.isNewContact(
                tracking: true,
                trackingReleasedSinceRelease: true
            )
        )
        #expect(UKPassiveNativeDragRateFastCoastPolicy.disarmReason(context) == .touchDown)
        #expect(UKPassiveNativeDragRateFastCoastPolicy.disarmReason(context) != nil)
    }

    @Test("The 100 ms grace remains a minimum after release")
    func minimumGraceOutlivesSlowSpeed() {
        let slow = UKPassiveNativeDragRateFastCoastPolicy.minimumSpeed - 1
        #expect(UKPassiveNativeDragRateFastCoastPolicy.disarmReason(
            .init(
                speedPointsPerSecond: slow,
                atBoundary: false,
                elapsed: UKPassiveNativeDragRateFastCoastPolicy.minimumGrace - 0.001,
                touching: false
            )
        ) == nil)
        #expect(UKPassiveNativeDragRateFastCoastPolicy.disarmReason(
            .init(
                speedPointsPerSecond: slow,
                atBoundary: false,
                elapsed: UKPassiveNativeDragRateFastCoastPolicy.minimumGrace,
                touching: false
            )
        ) != nil)
    }

    @Test("The coast stays armed at 300 points per second and disarms below it")
    func speedThreshold() {
        #expect(UKPassiveNativeDragRateFastCoastPolicy.disarmReason(
            .init(
                speedPointsPerSecond: UKPassiveNativeDragRateFastCoastPolicy.minimumSpeed,
                atBoundary: false,
                elapsed: 0.1,
                touching: false
            )
        ) == nil)
        #expect(UKPassiveNativeDragRateFastCoastPolicy.disarmReason(
            .init(
                speedPointsPerSecond: UKPassiveNativeDragRateFastCoastPolicy.minimumSpeed - 0.01,
                atBoundary: false,
                elapsed: 0.1,
                touching: false
            )
        ) != nil)
    }

    @Test("Boundary, touch and hard-cap inputs immediately disarm")
    func lifecycleCancellation() {
        let base = UKPassiveNativeDragRateFastCoastPolicy.Context(
            speedPointsPerSecond: 1_000,
            atBoundary: false,
            elapsed: 0.2,
            touching: false
        )
        for context in [
            UKPassiveNativeDragRateFastCoastPolicy.Context(
                speedPointsPerSecond: base.speedPointsPerSecond,
                atBoundary: true,
                elapsed: base.elapsed,
                touching: false
            ),
            UKPassiveNativeDragRateFastCoastPolicy.Context(
                speedPointsPerSecond: base.speedPointsPerSecond,
                atBoundary: false,
                elapsed: base.elapsed,
                touching: true
            ),
            UKPassiveNativeDragRateFastCoastPolicy.Context(
                speedPointsPerSecond: base.speedPointsPerSecond,
                atBoundary: false,
                elapsed: UKPassiveNativeDragRateFastCoastPolicy.maximumDuration,
                touching: false
            ),
        ] {
            #expect(UKPassiveNativeDragRateFastCoastPolicy.disarmReason(context) != nil)
        }
    }

    @Test("The fallback uses the release model's 0.998 per millisecond decay")
    func modeledFallback() throws {
        let modeled = try #require(
            UKPassiveNativeDragRateFastCoastPolicy.modeledSpeed(
                releaseVelocityPointsPerSecond: -1_000,
                elapsed: 0.2
            )
        )
        let expected = 1_000 * pow(
            UKPassiveNativeDragRateFastCoastPolicy.modeledDecelerationRatePerMillisecond,
            200
        )
        #expect(abs(modeled - expected) < 0.000_001)
    }
}
