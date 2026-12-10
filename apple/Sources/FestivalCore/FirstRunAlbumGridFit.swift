import Foundation

// MARK: - Album grid fit

/// Whole, square artwork tiles fitted to a first-run Shop stage.
public struct FirstRunAlbumGridFit: Equatable, Sendable {
    /// Web Shop grid spacing.
    public static let gap = 4.0
    /// Smallest web column count.
    public static let minColumns = 2
    /// Web `MAX_COLS`.
    public static let maxColumns = 5
    /// Smallest touch-independent artwork side.
    public static let minSide = 44.0

    /// Number of complete columns.
    public let columns: Int
    /// Number of complete rows.
    public let rows: Int
    /// Pixel-floored tile side.
    public let side: Double

    /// Creates a fitted grid.
    public init(columns: Int, rows: Int, side: Double) {
        self.columns = max(0, columns)
        self.rows = max(0, rows)
        self.side = max(0, side)
    }

    /// Solves the largest whole square grid for a stage.
    ///
    /// - Parameters:
    ///   - width: Available width in points.
    ///   - height: Available height in points.
    ///   - scale: Display scale used for pixel flooring.
    /// - Returns: A 2...5-column fit, or an empty fit for unusable geometry.
    public static func solve(width: Double, height: Double, scale: Double) -> Self {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else {
            return .init(columns: 0, rows: 0, side: 0)
        }
        let pixelScale = scale.isFinite ? max(1, scale) : 1
        let columns = (minColumns...maxColumns).reversed().first {
            side(width: width, columns: $0, scale: pixelScale) >= minSide
        } ?? minColumns
        let side = Self.side(width: width, columns: columns, scale: pixelScale)
        guard side > 0 else { return .init(columns: 0, rows: 0, side: 0) }
        let rows = Int(floor((height + gap) / (side + gap)))
        if rows >= 1 { return .init(columns: columns, rows: rows, side: side) }
        let clamped = floor(height * pixelScale) / pixelScale
        return .init(columns: columns, rows: 1, side: clamped)
    }

    /// Refits a solved grid to a sparse song pool without shrinking below the stage fit.
    ///
    /// - Parameters:
    ///   - poolCount: Number of available tiles.
    ///   - width: Available width in points.
    ///   - height: Available height in points.
    ///   - scale: Display scale used for pixel flooring.
    /// - Returns: The effective web column fit, or this fit when no refit is needed.
    public func fitted(toPool poolCount: Int, width: Double, height: Double, scale: Double) -> Self {
        guard poolCount > 0, poolCount < columns * rows else { return self }
        let pixelScale = scale.isFinite ? max(1, scale) : 1
        let columns = max(Self.minColumns, min(self.columns, (poolCount + rows - 1) / rows))
        let rows = (poolCount + columns - 1) / columns
        let widthSide = Self.side(width: width, columns: columns, scale: pixelScale)
        let heightSide = (height - Double(rows - 1) * Self.gap) / Double(rows)
        let side = floor(min(widthSide, heightSide) * pixelScale) / pixelScale
        return .init(columns: columns, rows: rows, side: side)
    }

    /// Number of tiles the solved grid can display.
    public var capacity: Int { columns * rows }

    private static func side(width: Double, columns: Int, scale: Double) -> Double {
        floor((width - Double(columns - 1) * gap) / Double(columns) * scale) / scale
    }
}
