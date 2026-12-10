import Foundation

/// Deterministic local path art used by the interactive Song Info first-run lesson.
///
/// The sample carries no song, score or service data; it only demonstrates the staff shape.
public enum FirstRunPathSample {
    /// One illustrative note on a five-lane path staff.
    public struct Note: Equatable, Sendable {
        /// Zero-based beat in the four-measure staff.
        public let beat: Int
        /// Zero-based lane, with green at zero.
        public let lane: Int
        /// Whether this note is the lesson's star note.
        public let isStar: Bool

        /// Creates one note.
        public init(beat: Int, lane: Int, isStar: Bool) {
            self.beat = beat
            self.lane = lane
            self.isStar = isStar
        }
    }

    /// One complete four-measure staff.
    public struct Staff: Equatable, Sendable {
        /// Notes in beat order.
        public let notes: [Note]
        /// Measure holding the activation band.
        public let bandMeasure: Int

        /// Creates one staff.
        public init(notes: [Note], bandMeasure: Int) {
            self.notes = notes
            self.bandMeasure = bandMeasure
        }
    }

    /// A note centre guaranteed to leave a glyph radius of clearance inside a staff.
    public struct NotePoint: Equatable, Sendable {
        /// Horizontal coordinate in points.
        public let x: Double
        /// Vertical coordinate in points.
        public let y: Double

        /// Creates a point.
        ///
        /// - Parameters:
        ///   - x: Horizontal coordinate in points.
        ///   - y: Vertical coordinate in points.
        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    /// Builds the same signature for a given staff, instrument and difficulty.
    ///
    /// - Parameters:
    ///   - index: Zero-based staff index.
    ///   - instrument: Displayed chart instrument.
    ///   - difficulty: Displayed path difficulty.
    /// - Returns: A bounded deterministic staff sample.
    public static func staff(
        index: Int, instrument: Instrument, difficulty: PathDifficulty
    ) -> Staff {
        let instruments: [Instrument] = [.lead, .bass, .drums, .vocals]
        let instrumentIndex = instruments.firstIndex(of: instrument) ?? 0
        let difficultyIndex = PathDifficulty.allCases.firstIndex(of: difficulty) ?? 0
        let count = 4 + difficultyIndex * 2
        let notes = (0..<count).map { note in
            Note(
                beat: min(15, (16 * note) / count),
                lane: (note + instrumentIndex + max(0, index)) % 5,
                isStar: note == 1
            )
        }
        return Staff(
            notes: notes,
            bandMeasure: (instrumentIndex + difficultyIndex + max(0, index)) % 4
        )
    }

    /// Places one note inside a staff-sized note lane with edge clearance for its glyph.
    ///
    /// - Parameters:
    ///   - note: The note to place.
    ///   - width: Full staff width in points.
    ///   - height: Full staff height in points.
    ///   - glyphRadius: Maximum radius of the note glyph.
    /// - Returns: The glyph's centre in the staff's coordinate space.
    public static func notePoint(
        for note: Note, width: Double, height: Double, glyphRadius: Double
    ) -> NotePoint {
        let inset = max(0, min(glyphRadius, width / 2, height / 2))
        let laneWidth = max(0, width - inset * 2)
        let laneHeight = max(0, height - inset * 2)
        return NotePoint(
            x: inset + laneWidth * Double(note.beat) / 16,
            y: inset + laneHeight * Double(note.lane) / 4
        )
    }

    /// Counts whole 36 pt staves on a 58 pt pitch in a measured chart.
    ///
    /// - Parameters:
    ///   - chartHeight: Available paper-pane height.
    ///   - staffTop: First staff's measured top coordinate.
    /// - Returns: Number of complete staves that fit.
    public static func staffCount(chartHeight: Double, staffTop: Double) -> Int {
        let usable = chartHeight - 8 - staffTop
        guard usable >= 36 else { return 0 }
        return max(1, 1 + Int(floor((usable - 36) / 58)))
    }
}
