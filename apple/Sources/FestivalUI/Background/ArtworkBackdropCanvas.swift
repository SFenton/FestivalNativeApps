import CoreGraphics
import Foundation

// MARK: - Song cover model

/// One song's still album art layered above the carousel.
///
/// Mirrors the web's `BackgroundImage` (`FortniteFestivalWeb/src/components/page/BackgroundImage.tsx`):
/// the song cover fades in over the shared animated background with
/// `opacity 300ms ease` once its image is ready, and fades back out when a
/// carousel page returns. It never grows out of the tapped list tile.
struct SongOverlay: Equatable, Identifiable {
    let id = UUID()
    /// Artwork path, or empty for a song without art (brand surface).
    let raw: String
    /// Decoded, bounded cover; nil shows the opaque brand surface.
    let image: CGImage?
    /// Fade-in start instant.
    let start: Date

    /// Web `TRANSITION_MS` (300 ms) for the background image opacity.
    static let fadeDuration: TimeInterval = 0.3

    /// Fade-in opacity at a render instant.
    ///
    /// - Parameter date: Render time.
    /// - Returns: Opacity in 0...1 on the CSS `ease` curve.
    func opacity(at date: Date) -> Double {
        opacity(at: date, stillBackground: DebugAnimationOverride.stillBackground)
    }

    /// Evaluate a reveal with an explicit deterministic-still override.
    ///
    /// - Parameters:
    ///   - date: Render time.
    ///   - stillBackground: True for an immediate cut.
    /// - Returns: Opacity in 0...1.
    func opacity(at date: Date, stillBackground: Bool) -> Double {
        guard !stillBackground else { return 1 }
        return BackdropEasing.cssEase(date.timeIntervalSince(start) / Self.fadeDuration)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

/// A cover fading away (back to the carousel, or replaced by another song).
struct ExitingOverlay: Equatable {
    let overlay: SongOverlay
    let start: Date
    /// Opacity the cover had when its exit began (an interrupted fade-in exits from there).
    let from: Double

    /// Exit length in seconds (same 300 ms `ease` as the entrance).
    static let duration: TimeInterval = SongOverlay.fadeDuration

    /// Begin fading a cover out from wherever its entrance had reached.
    ///
    /// - Parameters:
    ///   - overlay: Cover leaving the screen.
    ///   - start: Exit start instant.
    init(overlay: SongOverlay, start: Date) {
        self.overlay = overlay
        self.start = start
        from = overlay.opacity(at: start)
    }

    /// Fade-out opacity at a render instant.
    ///
    /// - Parameter date: Render time.
    /// - Returns: Opacity in 0...`from`.
    func opacity(at date: Date) -> Double {
        from * (1 - BackdropEasing.cssEase(date.timeIntervalSince(start) / Self.duration))
    }
}

/// One cover layer as drawn: entering/held, or exiting.
///
/// Keyed by the cover's id, so a cover that starts exiting keeps its view
/// identity and animates on from its current opacity instead of restarting.
struct CoverLayer: Identifiable, Equatable {
    let overlay: SongOverlay
    let exit: ExitingOverlay?

    var id: UUID { overlay.id }

    /// Opacity at a render instant.
    ///
    /// - Parameter date: Render time.
    /// - Returns: Opacity in 0...1.
    func opacity(at date: Date) -> Double {
        exit?.opacity(at: date) ?? overlay.opacity(at: date)
    }

    /// Opacity this layer settles at.
    var target: Double { exit == nil ? 1 : 0 }

    /// Seconds of the running fade left at an instant (0 when settled).
    ///
    /// - Parameter date: Render time.
    /// - Returns: Remaining seconds.
    func remaining(at date: Date) -> TimeInterval {
        guard !DebugAnimationOverride.stillBackground else { return 0 }
        let start = exit?.start ?? overlay.start
        return max(0, SongOverlay.fadeDuration - date.timeIntervalSince(start))
    }

    /// Layers to draw, exiting beneath entering.
    ///
    /// - Parameters:
    ///   - overlay: Entering or held cover.
    ///   - exiting: Cover fading away.
    /// - Returns: Bottom-to-top layers.
    static func layers(overlay: SongOverlay?, exiting: ExitingOverlay?) -> [CoverLayer] {
        var result: [CoverLayer] = []
        if let exiting, exiting.overlay.id != overlay?.id {
            result.append(CoverLayer(overlay: exiting.overlay, exit: exiting))
        }
        if let overlay { result.append(CoverLayer(overlay: overlay, exit: nil)) }
        return result
    }

    /// Whether this layer is a held, opaque cover that can fully occlude the carousel.
    ///
    /// A layer beginning its exit may still report opacity one at the start instant;
    /// the carousel must remain painted underneath its entire fade-out.
    ///
    /// - Parameter date: Shared-clock planning instant.
    /// - Returns: Whether the carousel can stop painting beneath this cover.
    func blocksCarousel(at date: Date) -> Bool {
        exit == nil && opacity(at: date) >= 0.999
    }
}

/// Shared geometry for the native artwork backdrop.
enum ArtworkBackdropCanvas {
    /// Longest decoded edge for a full-screen cover.
    ///
    /// - Parameters:
    ///   - size: Backdrop size in points.
    ///   - displayScale: Screen scale, capped at two to bound memory.
    /// - Returns: Pixel bound in 96...1024.
    static func maxPixels(for size: CGSize, displayScale: CGFloat) -> Int {
        min(1024, max(96, Int((max(size.width, size.height)
            * min(displayScale, 2)).rounded(.up))))
    }
}
