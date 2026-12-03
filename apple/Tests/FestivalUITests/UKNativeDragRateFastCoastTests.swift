import Foundation
import Testing
@testable import FestivalUI

@MainActor
@Suite("Native drag-rate fast coast")
struct UKNativeDragRateFastCoastTests {
    @Test("The 100 ms grace remains a minimum after release")
    func minimumGraceOutlivesSlowSpeed() {
        let slow = UKPassiveNativeDragRateFastCoastPolicy.minimumSpeed - 1
        #expect(UKPassiveNativeDragRateFastCoastPolicy.shouldRemainArmed(
            .init(
                speedPointsPerSecond: slow,
                atBoundary: false,
                elapsed: UKPassiveNativeDragRateFastCoastPolicy.minimumGrace - 0.001,
                touching: false
            )
        ))
        #expect(!UKPassiveNativeDragRateFastCoastPolicy.shouldRemainArmed(
            .init(
                speedPointsPerSecond: slow,
                atBoundary: false,
                elapsed: UKPassiveNativeDragRateFastCoastPolicy.minimumGrace,
                touching: false
            )
        ))
    }

    @Test("The coast stays armed at 300 points per second and disarms below it")
    func speedThreshold() {
        #expect(UKPassiveNativeDragRateFastCoastPolicy.shouldRemainArmed(
            .init(
                speedPointsPerSecond: UKPassiveNativeDragRateFastCoastPolicy.minimumSpeed,
                atBoundary: false,
                elapsed: 0.1,
                touching: false
            )
        ))
        #expect(!UKPassiveNativeDragRateFastCoastPolicy.shouldRemainArmed(
            .init(
                speedPointsPerSecond: UKPassiveNativeDragRateFastCoastPolicy.minimumSpeed - 0.01,
                atBoundary: false,
                elapsed: 0.1,
                touching: false
            )
        ))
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
            #expect(!UKPassiveNativeDragRateFastCoastPolicy.shouldRemainArmed(context))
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
