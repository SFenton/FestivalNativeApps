import Testing
@testable import FestivalCore

@Suite("FirstRunInstrumentRotation")
struct FirstRunInstrumentRotationTests {
    @Test("Cycles visible instruments in canonical order and wraps")
    func cycles() {
        var rotation = FirstRunInstrumentRotation(
            visibleInstruments: [.drums, .bass, .lead, .bass]
        )
        #expect(rotation.visibleInstruments == [.lead, .bass, .drums])
        #expect(rotation.selectedInstrument == .lead)
        #expect(rotation.deadline.interval == FirstRunDemoTiming.swapInterval)

        let firstAdvance = rotation.advance()
        #expect(firstAdvance)
        #expect(rotation.selectedInstrument == .bass)
        let secondAdvance = rotation.advance()
        #expect(secondAdvance)
        #expect(rotation.selectedInstrument == .drums)
        let wrappedAdvance = rotation.advance()
        #expect(wrappedAdvance)
        #expect(rotation.selectedInstrument == .lead)
    }

    @Test("Visible changes retain or clamp the selection")
    func visibleChanges() {
        var rotation = FirstRunInstrumentRotation(visible: [.lead, .bass, .drums])
        rotation.advance()
        rotation.advance()
        #expect(rotation.selectedInstrument == .drums)

        let trimmed = rotation.setVisibleInstruments([.lead, .bass])
        #expect(trimmed)
        #expect(rotation.selectedInstrument == .bass)
        let reordered = rotation.setVisibleInstruments([.bass, .lead])
        #expect(!reordered)
        #expect(rotation.selectedInstrument == .bass)

        rotation.setVisibleInstruments([])
        #expect(rotation.selectedInstrument == nil)
        rotation.setVisibleInstruments([.vocals])
        #expect(rotation.selectedInstrument == .vocals)
        let singleAdvance = rotation.advance()
        #expect(!singleAdvance)
    }

    @Test("User interaction permanently stops the slide visit until reset")
    func interactionStop() {
        var rotation = FirstRunInstrumentRotation(visible: [.lead, .bass])
        #expect(rotation.canRotate(isActive: true))

        rotation.markUserInteracted()
        #expect(!rotation.canRotate(isActive: true))
        let stoppedAdvance = rotation.advance()
        #expect(!stoppedAdvance)
        #expect(rotation.selectedInstrument == .lead)

        rotation.reset()
        #expect(!rotation.userInteracted)
        #expect(rotation.canRotate(isActive: true))
        #expect(rotation.selectedInstrument == .lead)
        #expect(rotation.deadline.remaining == FirstRunDemoTiming.swapInterval)
    }

    @Test("Pausing retains the remaining deadline and reset rearms it")
    func pauseAndReset() {
        var rotation = FirstRunInstrumentRotation(visible: [.lead, .bass])
        rotation.pause(after: .milliseconds(1_750))
        #expect(rotation.deadline.remaining == .milliseconds(3_250))
        #expect(!rotation.canRotate(isActive: true, isPaused: true))

        rotation.reset()
        #expect(rotation.deadline.remaining == FirstRunDemoTiming.swapInterval)
    }

    @Test("Inactive, assistive, still, opaque and background states gate rotation")
    func playbackGates() {
        let rotation = FirstRunInstrumentRotation(visible: [.lead, .bass])
        #expect(rotation.canRotate(isActive: true))
        #expect(!rotation.canRotate(isActive: false))
        #expect(!rotation.canRotate(isActive: true, isPaused: true))
        #expect(!rotation.canRotate(isActive: true, reduceMotion: true))
        #expect(!rotation.canRotate(isActive: true, voiceOver: true))
        #expect(!rotation.canRotate(isActive: true, switchControl: true))
        #expect(!rotation.canRotate(isActive: true, stillBackground: true))
        #expect(!rotation.canRotate(isActive: true, opaqueCard: true))
        #expect(!rotation.canRotate(isActive: true, sceneActive: false))
    }
}
