import CoreGraphics
import Foundation
import FestivalCore
import FestivalDesign

// MARK: - Tile model

/// One value/label tile in a player-page stat grid (web `StatBox`).
///
/// `id` is a stable key within its grid (for example `songs-played`), never a fresh
/// `UUID`: a fresh identity on every render would remove and re-insert every tile,
/// causing tiles to cross-fade mid-push and mid-scroll.
struct StatTile: Identifiable {
    /// Stable key within the grid; also the accessibility identifier suffix.
    let id: String
    let label: String
    let value: String
    var tint: BrandColor?
    /// Draw five gold stars (`StarRating`, web `GoldStars`) instead of `value`.
    var goldStars = false
    /// Where a tap goes; nil for a plain, non-interactive tile.
    var link: PlayerStatLink?
    /// Still loading: the value is drawn as a redacted placeholder of the same size.
    var isPlaceholder = false
}

/// Shared spoken hints and value typography for native stat tiles.
enum StatTilePresentation {
    /// The Player profile's tile identifier prefix.
    static let playerIdentifierPrefix = "fst.player.stat"

    /// - Parameter accessibility: Whether accessibility text sizing is enabled.
    /// - Returns: The value's line limit.
    static func valueLineLimit(accessibility: Bool) -> Int { accessibility ? 2 : 1 }

    /// - Parameter accessibility: Whether accessibility text sizing is enabled.
    /// - Returns: The minimum scale for a tile that allows shrinking to fit.
    static func valueMinimumScale(accessibility: Bool) -> CGFloat { accessibility ? 0.5 : 0.6 }

    /// - Parameter link: Where the tile goes.
    /// - Returns: The VoiceOver hint for that destination.
    static func hint(for link: PlayerStatLink) -> String {
        switch link {
        case .songs: "Shows these songs in Songs"
        case .songDetail, .bandSongDetail: "Opens the song"
        case .fullRankings: "Opens the full rankings"
        case .bandRankings: "Opens the band rankings"
        }
    }
}

// MARK: - Grid

/// Equal-width columns (``StatGridColumns/count(forWidth:minimumTileWidth:spacing:)``)
/// with each row as tall as its tallest tile; across an iPhone Duo book-pose fold, the
/// same count on each side with the centre gutter on the fold (``HingeColumns``).
struct StatTileGridLayout {
    var spacing: CGFloat = StatGridColumns.spacing
    /// Narrowest tile before a column is dropped (wider at accessibility sizes).
    var minimumTileWidth: Double = StatGridColumns.minimumTileWidth
    /// Fewest columns (one at accessibility sizes).
    var minimumColumns: Int = StatGridColumns.minimumColumns
    /// The fold's band across the grid, or nil; ignored unless it matches the width.
    var band: HingeBand?

    /// Every column's leading x and width for a width: hinge-aligned when ``band``
    /// matches it, otherwise ``metrics(for:)``'s equal columns.
    ///
    /// - Parameter width: Grid width; nil lays out at the two-column ideal.
    /// - Returns: One (x, width) per column.
    func columnFrames(for width: CGFloat?) -> [(x: CGFloat, width: CGFloat)] {
        if let band, let width, abs(band.width - width) < 0.5 {
            let spec = HingeColumns.spec(
                band: band, spacing: spacing, perSide: .fit(minimum: CGFloat(minimumTileWidth))
            )
            return zip(spec.offsets, spec.widths).map { (x: $0, width: $1) }
        }
        let (columns, tileWidth) = metrics(for: width)
        return (0 ..< columns).map { (x: CGFloat($0) * (tileWidth + spacing), width: tileWidth) }
    }

    /// Column count and tile width for a proposed width.
    ///
    /// - Parameter width: Proposed grid width; nil lays out at the two-column ideal.
    /// - Returns: Columns and the width of one tile.
    func metrics(for width: CGFloat?) -> (columns: Int, tileWidth: CGFloat) {
        let resolved = width ?? CGFloat(StatGridColumns.minimumTileWidth * 2) + spacing
        let columns = StatGridColumns.count(
            forWidth: Double(resolved), minimumTileWidth: minimumTileWidth, spacing: Double(spacing),
            minimumColumns: minimumColumns
        )
        let tileWidth = max(0, (resolved - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        return (columns, tileWidth)
    }
}
