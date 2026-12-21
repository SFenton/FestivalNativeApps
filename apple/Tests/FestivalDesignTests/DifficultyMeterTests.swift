import Testing
@testable import FestivalDesign

/// Seven source values have seven distinct visible filled-bar states.
@Test(arguments: Array(0...6))
func rawDifficultyStates(_ level: Int) {
    #expect(DifficultyMeter.filledBars(level: Double(level), raw: true) == level + 1)
}

/// Out-of-range web data cannot draw outside the seven-bar meter.
@Test func clampedDifficultyStates() {
    #expect(DifficultyMeter.filledBars(level: -10, raw: true) == 1)
    #expect(DifficultyMeter.filledBars(level: 50, raw: true) == 7)
    #expect(DifficultyMeter.filledBars(level: -1, raw: false) == 1)
    #expect(DifficultyMeter.filledBars(level: 9, raw: false) == 7)
    #expect(DifficultyMeter.filledBars(level: 5.9, raw: true) == 6)
    #expect(DifficultyMeter.filledBars(level: 3.5, raw: false) == 3)
    #expect(DifficultyMeter.displayLevel(level: 3.5, raw: false) == 3.5)
    #expect(DifficultyMeter.filledBars(level: .nan, raw: true) == 0)
}

@Test func difficultySpokenLabelsAndGeometryRemainStable() {
    #expect(DifficultyMeter.accessibilityLabel(level: 3.5, raw: false) == "Difficulty 3.5 of 7")
    #expect(DifficultyMeter.accessibilityLabel(level: 3.5, raw: true) == "Difficulty 4 of 7")
    #expect(DifficultyMeter.barCount == 7)
    #expect(DifficultyMeter.size.width == 62)
    #expect(DifficultyMeter.size.height == 20)
    #expect(DifficultyMeter.barPitch == 9)
    #expect(DifficultyMeter.filledAlpha == 1)
    #expect(DifficultyMeter.unfilledAlpha == 0.4)
}
