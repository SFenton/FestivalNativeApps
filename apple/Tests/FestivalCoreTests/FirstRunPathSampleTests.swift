import Foundation
import Testing
@testable import FestivalCore

@Suite("FirstRunPathSample")
struct FirstRunPathSampleTests {
    @Test("All instrument and difficulty samples are deterministic and valid")
    func samples() {
        let instruments: [Instrument] = [.lead, .bass, .drums, .vocals]
        var signatures: Set<String> = []
        for instrument in instruments {
            for difficulty in PathDifficulty.allCases {
                let staff = FirstRunPathSample.staff(
                    index: 0, instrument: instrument, difficulty: difficulty
                )
                let difficultyIndex = PathDifficulty.allCases.firstIndex(of: difficulty)!
                #expect(staff.notes.count == 4 + difficultyIndex * 2)
                #expect(staff.notes.allSatisfy { (0..<5).contains($0.lane) })
                #expect(staff.notes.allSatisfy { (0..<16).contains($0.beat) })
                #expect(staff.notes.count(where: \.isStar) == 1)
                #expect((0..<4).contains(staff.bandMeasure))
                signatures.insert(
                    staff.notes.map { "\($0.beat)-\($0.lane)-\($0.isStar)" }.joined(separator: ",")
                        + ":\(staff.bandMeasure)"
                )
                #expect(
                    staff == FirstRunPathSample.staff(
                        index: 0, instrument: instrument, difficulty: difficulty
                    )
                )
            }
        }
        #expect(signatures.count == 16)
    }

    @Test(arguments: [
        (height: 0.0, staffTop: 50.0, count: 0),
        (height: 93.0, staffTop: 50.0, count: 0),
        (height: 94.0, staffTop: 50.0, count: 1),
        (height: 152.0, staffTop: 50.0, count: 2),
        (height: 260.0, staffTop: 50.0, count: 3),
    ])
    func wholeStaffCount(input: (height: Double, staffTop: Double, count: Int)) {
        #expect(
            FirstRunPathSample.staffCount(
                chartHeight: input.height, staffTop: input.staffTop
            ) == input.count
        )
    }

    @Test("Edge notes keep their whole glyph inside the staff")
    func noteGlyphClearance() {
        let radius = 3.5
        let width = 247.0
        let height = 36.0
        for beat in 0..<16 {
            for lane in 0..<5 {
                let point = FirstRunPathSample.notePoint(
                    for: NotePointFixture(beat: beat, lane: lane, isStar: false), width: width,
                    height: height, glyphRadius: radius
                )
                #expect(point.x >= radius && point.x + radius <= width)
                #expect(point.y >= radius && point.y + radius <= height)
            }
        }

    }

    @Test("Text-mode activation rows are deterministic and local for every sample")
    func textActivations() {
        var signatures: Set<String> = []
        let instruments: [Instrument] = [.lead, .bass, .drums, .vocals]
        for instrument in instruments {
            for difficulty in PathDifficulty.allCases {
                let rows = FirstRunPathSample.activations(
                    instrument: instrument, difficulty: difficulty
                )
                #expect(rows.count == 4)
                #expect(rows.map(\.number) == [1, 2, 3, 4])
                #expect(rows.allSatisfy { $0.beat >= 0 && $0.seconds >= 0 })
                #expect(rows.allSatisfy {
                    $0.odPercent.map { (0...100).contains($0) } ?? true
                })
                #expect(rows.allSatisfy { !$0.frets.isEmpty })
                signatures.insert(rows.map {
                    "\($0.beat)-\($0.seconds)-\($0.frets.joined(separator: "."))"
                }.joined(separator: "|"))
                let repeated = FirstRunPathSample.activations(
                    instrument: instrument, difficulty: difficulty
                )
                #expect(
                    rows.map {
                        "\($0.number)-\($0.beat)-\($0.seconds)-\($0.odPercent ?? -1)"
                            + "-\($0.scoreBeforeActivation ?? -1)-\($0.frets)"
                    }
                        == repeated.map {
                            "\($0.number)-\($0.beat)-\($0.seconds)-\($0.odPercent ?? -1)"
                                + "-\($0.scoreBeforeActivation ?? -1)-\($0.frets)"
                        }
                )
            }
        }
        #expect(signatures.count >= 4)
    }
}
private typealias NotePointFixture = FirstRunPathSample.Note

