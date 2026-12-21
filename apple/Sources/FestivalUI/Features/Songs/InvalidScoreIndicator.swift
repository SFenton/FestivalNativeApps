import CoreGraphics
import FestivalCore
import FestivalDesign

// MARK: - Glyph

/// The Songs row's invalid-score glyph (web `InvalidScoreIcon`): a red alert circle when
/// Filter Invalid Scores replaced or dropped a score, a gold warning when every described
/// score is kept above the CHOpt maximum by an Over CHOpt Threshold filter. It pulses
/// like the web's `choptIconPulse` (an SF Symbols pulse, HIG Motion: "Consider animated
/// SF Symbols"), held still by Reduce Motion, an inactive scene or the UI-test still
/// override.
///
/// It is drawn inside the row and hidden from accessibility; its button is placed over
/// it outside the row's link.
enum InvalidScoreGlyph {

    /// SF Symbol for a warning's tone.
    ///
    /// - Parameter warning: The row's warning.
    /// - Returns: `exclamationmark.triangle.fill` (web `IoWarning`) or
    ///   `exclamationmark.circle` (web `IoAlertCircleOutline`).
    static func symbol(for warning: InvalidScoreWarning) -> String {
        warning.isOverThreshold ? "exclamationmark.triangle.fill" : "exclamationmark.circle"
    }

    /// Glyph colour (web `Colors.gold` / `Colors.statusRed`).
    ///
    /// - Parameter warning: The row's warning.
    /// - Returns: Gold or red.
    static func color(for warning: InvalidScoreWarning) -> BrandColor {
        warning.isOverThreshold ? BrandTokens.gold : BrandTokens.statusRed
    }
}
