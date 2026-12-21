import CoreGraphics

/// The website's seven 8-by-20 parallelograms with one-point spacing.
public enum DifficultyMeter {
    // MARK: - Geometry

    public static let barCount = 7
    public static let size = CGSize(width: 62, height: 20)
    public static let barPitch: CGFloat = 9
    public static let filledAlpha: CGFloat = 1
    public static let unfilledAlpha: CGFloat = 0.4

    /// Preserve fractional display labels while raw server values are truncated.
    ///
    /// - Parameters:
    ///   - level: Source difficulty number.
    ///   - raw: Whether the source uses the 0-6 scale.
    /// - Returns: Visible numeric level on the 1-7 scale.
    nonisolated public static func displayLevel(level: Double, raw: Bool) -> Double {
        raw
            ? min(max(level.rounded(.towardZero), 0), 6) + 1
            : min(max(level, 1), 7)
    }

    /// Convert the two difficulty scales to the count of filled bars.
    ///
    /// - Parameters:
    ///   - level: Raw or display difficulty number.
    ///   - raw: Whether the supplied level is in the 0-6 raw scale.
    /// - Returns: A clamped number of visible filled bars, from 1 through 7.
    nonisolated public static func filledBars(level: Double, raw: Bool) -> Int {
        guard level.isFinite else { return 0 }
        return Int(displayLevel(level: level, raw: raw).rounded(.down))
    }

    /// The spoken label: "Difficulty 4 of 7", keeping a fractional display level.
    ///
    /// - Parameters:
    ///   - level: Numeric difficulty from the song model (finite).
    ///   - raw: Whether the source uses the 0-6 scale.
    /// - Returns: The label both native renderers speak.
    nonisolated public static func accessibilityLabel(level: Double, raw: Bool) -> String {
        let displayed = displayLevel(level: level, raw: raw)
        let filled = filledBars(level: level, raw: raw)
        return "Difficulty \(displayed == Double(filled) ? String(filled) : String(displayed)) of 7"
    }

}
