import CoreGraphics
import FestivalCore

/// Measures a song board, its widest one-line row and its widest band member line,
/// then stacks the section's rows when either would not fit
/// from the native board's measured row and band widths.
enum SongLeaderboardNameFit {
    /// Resolve the common multi-row decision from a renderer's one-line measurements.
    ///
    /// - Parameters:
    ///   - columns: The section's fitted columns, before wrapping.
    ///   - rowWidth: The available width inside the pane's row margins.
    ///   - scoreWidth: Required width for the widest score row, when measured.
    ///   - bandWidth: Required width for the widest band member row, when measured.
    nonisolated static func fittedColumns(
        _ columns: LeaderboardRowColumns, rowWidth: CGFloat, scoreWidth: CGFloat?, bandWidth: CGFloat?
    ) -> LeaderboardRowColumns {
        columns.fittingName(
            availableWidth: Double(rowWidth), requiredWidth: Double(requiredWidth(rows: scoreWidth, bands: bandWidth))
        )
    }

    /// The width the section's widest card needs on one line per name.
    ///
    /// - Parameters:
    ///   - rows: The one-line row probe's width, or nil when the section has no such rows.
    ///   - bands: The band card probe's width, or nil when the section has no band cards.
    /// - Returns: The wider of the two; zero (unmeasured, keep one line) when neither
    ///   applies or neither has been measured.
    nonisolated static func requiredWidth(rows: CGFloat?, bands: CGFloat?) -> CGFloat {
        max(rows ?? 0, bands ?? 0)
    }

    /// Whether a board decides between one-line rows and multi-row cards.
    ///
    /// - Parameters:
    ///   - subPage: The board is in a split's trailing pane beside its list page.
    ///   - size: The current Dynamic Type size.
    /// - Returns: True only in the trailing pane at non-accessibility sizes; elsewhere
    ///   long names keep marqueeing (leaderboard-row R3), and accessibility sizes
    ///   already stack and wrap every row.
    nonisolated static func fitsNames(subPage: Bool, size: FestivalDynamicTypeSize) -> Bool {
        subPage && !size.isAccessibilitySize
    }
}
