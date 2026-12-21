import CoreGraphics
import Foundation
import FestivalCore

/// Native, persistent first-slice preferences and additive accessibility aids.
enum SettingsScreen {
    // MARK: - Instrument and metadata policies

    /// Preserve at least one visible instrument, not a metadata minimum.
    ///
    /// - Parameters:
    ///   - activeCount: Number of enabled chart visibility switches.
    ///   - currentlyShown: Whether this switch would turn off a visible chart.
    /// - Returns: True when an instrument toggle is allowed.
    nonisolated static func canToggleInstrument(activeCount: Int, currentlyShown: Bool) -> Bool {
        !currentlyShown || activeCount > 1
    }
}

// MARK: - Readable width

/// Caps a page's content to readable columns and centers it on a regular-width window
/// (Duo unfolded, iPad, Mac), instead of stretching every toggle row edge to edge:
/// one 680 pt column, or two side by side when Settings splits its sections in wide
/// landscape (pattern `wide-columns` R7, #355). A compact window (iPhone, Duo folded)
/// is unaffected: this only activates once a caller passes `isRegularWidth: true`.
enum ReadableWidthContainer {
    /// Roughly a Dynamic Type–friendly settings form width, well under an iPad or
    /// unfolded Duo's full window.
    static let columnWidth: CGFloat = 680

    /// The cap for `columns` readable columns and the gutters between them.
    ///
    /// - Parameter columns: Columns side by side (at least 1).
    /// - Returns: The maximum content width in points.
    static func maxWidth(columns: Int) -> CGFloat {
        let count = CGFloat(max(1, columns))
        return columnWidth * count + WideColumns.spacing * (count - 1)
    }
}

/// The eight independent song-metadata visibility controls.
enum MetadataField: String, CaseIterable, Identifiable, Hashable {
    case score
    case percentage
    case percentile
    case season
    case intensity
    case difficulty
    case stars
    case lastPlayed

    var id: Self { self }
    var label: String {
        switch self {
        case .score: "Score"
        case .percentage: "Percentage"
        case .percentile: "Percentile"
        case .season: "Season Achieved"
        case .intensity: "Intensity"
        case .difficulty: "Difficulty"
        case .stars: "Stars"
        case .lastPlayed: "Last Played"
        }
    }

    /// Row title in the Song Row Visual Order list (web `METADATA_SORT_DISPLAY`).
    var reorderLabel: String {
        self == .intensity ? "Song Intensity" : label
    }

    // MARK: - Song row order

    /// The web's `DEFAULT_METADATA_ORDER` (`utils/songSettings.ts`): Stars sits after
    /// Percentile, unlike the Show Instrument Metadata switches' order (`allCases`). It
    /// is the Song Row Visual Order list's starting order and the order Songs rows use
    /// while Independent Visual Order is off (the web's sort metadata priority, which
    /// Apple doesn't let people edit yet).
    static let defaultSongRowOrder: [MetadataField] = [
        .score, .percentage, .percentile, .stars, .season, .intensity, .difficulty, .lastPlayed,
    ]

    /// Restore the saved Song Row Visual Order (`fst.settings.songRowVisualOrder`):
    /// known fields once each in their saved order, then any missing field in
    /// ``defaultSongRowOrder`` (a field added in an update, or corrupt data).
    ///
    /// - Parameter raw: Comma-joined raw values as `@AppStorage` wrote them.
    /// - Returns: Every field exactly once.
    static func savedSongRowOrder(_ raw: String) -> [MetadataField] {
        var seen = Set<MetadataField>()
        let saved = raw.split(separator: ",")
            .compactMap { MetadataField(rawValue: String($0)) }
            .filter { seen.insert($0).inserted }
        return saved + defaultSongRowOrder.filter { seen.insert($0).inserted }
    }

    /// The order Songs rows show score fields in (web `SongsPage.visibleMetadataOrder`):
    /// the saved Song Row Visual Order only while Enable Independent Song Row Visual
    /// Order is on (issue #372), otherwise ``defaultSongRowOrder``.
    ///
    /// - Parameters:
    ///   - independent: `fst.settings.enableVisualOrder`.
    ///   - raw: `fst.settings.songRowVisualOrder`.
    /// - Returns: Every field exactly once.
    static func songRowOrder(independent: Bool, saved raw: String) -> [MetadataField] {
        independent ? savedSongRowOrder(raw) : defaultSongRowOrder
    }
}
