import Testing
@testable import FestivalUI

@MainActor
@Suite("Native drag-rate release grace")
struct UKNativeDragRateGraceTests {
    @Test("A decelerating release starts one fixed grace and expires at its deadline")
    func deceleratingReleaseExpiresOnce() {
        var grace = UKPassiveNativeDragRateReleaseGrace()
        let started = grace.transition(.release(willDecelerate: true), at: 10)
        #expect(started)
        let repeatedRelease = grace.transition(
            .release(willDecelerate: true),
            at: 10 + UKPassiveNativeDragRateReleaseGrace.releaseGrace / 2
        )
        #expect(repeatedRelease)
        let nearlyActive = grace.transition(
            .policy(allowsRelease: true),
            at: 10 + UKPassiveNativeDragRateReleaseGrace.releaseGrace - 0.001
        )
        #expect(nearlyActive)
        let expired = grace.transition(
            .policy(allowsRelease: true),
            at: 10 + UKPassiveNativeDragRateReleaseGrace.releaseGrace
        )
        #expect(!expired)
    }

    @Test("New contact, completed deceleration and policy changes cancel an active grace")
    func cancellationEventsEndGrace() {
        for event: UKPassiveNativeDragRateReleaseGrace.Event in [
            .newContact,
            .decelerationEnded,
            .policy(allowsRelease: false),
        ] {
            var grace = UKPassiveNativeDragRateReleaseGrace()
            let started = grace.transition(.release(willDecelerate: true), at: 1)
            let cancelled = !grace.transition(event, at: 1.01)
            #expect(started)
            #expect(cancelled)
        }
    }

    @Test("A release that will not decelerate never starts a grace")
    func nonDeceleratingReleaseHasNoGrace() {
        var grace = UKPassiveNativeDragRateReleaseGrace()
        let inactive = !grace.transition(.release(willDecelerate: false), at: 1)
        #expect(inactive)
        #expect(grace.remaining(at: 1.01) == nil)
    }
}
