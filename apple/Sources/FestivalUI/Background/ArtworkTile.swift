import Foundation
import ImageIO
import FestivalCore
import CoreGraphics

/// CGImage is immutable after ImageIO creation and safe to transfer to the UI actor.
struct PreparedArtwork: @unchecked Sendable {
    let image: CGImage
}

/// Share bounded ImageIO decoding between foreground tiles and page backgrounds.
enum ArtworkDecoding {
    /// Downsample and decode image bytes off the UI actor.
    ///
    /// - Parameters:
    ///   - data: Validated artwork bytes from the ephemeral process cache.
    ///   - maxPixels: Largest edge after display-scale allowance.
    /// - Returns: Immutable, decoded thumbnail.
    /// - Throws: `FestivalAPIError.invalidArtwork` for invalid data or dimensions.
    static func prepare(
        _ data: Data, maxPixels: Int, priority: TaskPriority = .utility
    ) async throws -> PreparedArtwork {
        guard (1...2048).contains(maxPixels) else {
            throw FestivalAPIError.invalidArtwork
        }
        return try await Task.detached(priority: priority) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                throw FestivalAPIError.invalidArtwork
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                source, 0, options as CFDictionary
            ) else {
                throw FestivalAPIError.invalidArtwork
            }
            return PreparedArtwork(image: thumbnail)
        }.value
    }
}

/// One thumbnail backed by ephemeral HTTP and a process-lifetime artwork cache.
///
/// Decorative in every state (HIG VoiceOver: "Exclude purely decorative images that
/// convey no useful or actionable information"): the song's title beside it names the
/// row, so the tile never reaches VoiceOver, even inside a row that combines its
/// children (Global Search, Band detail). Issue #403.
enum ArtworkTile {
    /// Calm symbol for every blocked or failed decorative cover.
    static let failureSymbol = "music.note"

    /// Longest decoded edge for a tile: three pixels per point covers every display scale.
    ///
    /// - Parameter size: Logical tile edge in points.
    /// - Returns: Bounded pixel edge passed to the decoded-art cache.
    static func decodedEdge(for size: CGFloat) -> Int {
        Int(size * 3)
    }
}
