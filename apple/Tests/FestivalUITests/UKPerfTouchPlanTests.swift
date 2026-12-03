#if FST_PERF_TOUCH_DRIVER
import Foundation
import Testing
@testable import FestivalUI

/// Offline coverage for the perf-only plan parser and per-frame velocity interpolation.
struct UKPerfTouchPlanTests {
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

    @Test func deepForwardRangeIncludesModeledCoastAndOneViewport() throws {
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
        #expect(plan.workload.reservesModeledForwardCoast)
        #expect(coast + 900 > 2_997)
    }

    @Test func deepFlicksPreserveSixteenChainedContacts() throws {
        let gestures = (0..<16).map { index in
            """
            {
              "direction": "\(index < 12 ? "forward" : "reverse")",
              "start_y": \(index < 12 ? 0.94 : 0.07),
              "end_y": \(index < 12 ? 0.07 : 0.94),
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
        #expect(plan.gestures.count == 16)
        #expect(plan.gestures.filter { $0.direction == .forward }.count == 12)
        #expect(plan.gestures.filter { $0.direction == .reverse }.count == 4)
        #expect(plan.gestures.allSatisfy { $0.gapAfter == 0.3 })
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
