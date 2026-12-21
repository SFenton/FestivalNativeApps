import CoreGraphics
import Foundation
#if os(macOS)
import AppKit
#endif

// MARK: - Star rating

/// A row of the web app's own star images (`public/star_white.png` and
/// `public/star_gold.png`, bundled as `star_white` / `star_gold` in
/// `Resources/Stars.xcassets`).
///
/// Ports the semantics of the web's `components/songs/metadata/MiniStars.tsx` and
/// `GoldStars.tsx`: the service's top score (six stars) is drawn as **five gold stars**,
/// anything else as that many white stars (at least one). Use this everywhere a star
/// count is shown instead of SF Symbol `star` / `star.fill`, so the app keeps the
/// game's recognizable star artwork.
///
/// The row is one accessibility element labelled like the web's `common.starCount` /
/// `common.goldStarCount` strings ("3 stars", "5 gold stars").
public enum StarRating {
    #if os(macOS)
    /// - Parameter gold: Whether to load the gold rather than white artwork.
    /// - Returns: The native image from FestivalUI's asset catalog.
    @MainActor static func image(gold: Bool) -> NSImage? {
        Bundle.module.image(forResource: assetName(gold: gold))
    }
    #endif

    // MARK: - Style

    /// Visual treatment, matching the two web components.
    public enum Style: Sendable {
        /// Plain star images in a tight row: the web's `GoldStars` and the inline
        /// rows in the Filter sheet and Suggestion cards (default 14 pt, 2 pt gap).
        case inline
        /// The web's `MiniStars`: each star centered in a 24 pt circle (20 pt star,
        /// 3 pt gap) that gets a 1.5 pt gold outline when the row is gold.
        case mini

        /// Star image edge before Dynamic Type scaling.
        var defaultSize: CGFloat { self == .inline ? 14 : 20 }
        /// Gap between stars before Dynamic Type scaling.
        var spacing: CGFloat { self == .inline ? 2 : 3 }
    }

    // MARK: - Semantics

    /// Resolve how many stars to draw and whether they are gold.
    ///
    /// - Parameters:
    ///   - stars: Raw service star count (`6` = gold).
    ///   - gold: Force the gold treatment.
    /// - Returns: Stars to draw (1...5) and whether to use the gold image.
    nonisolated static func display(stars: Int, gold: Bool) -> (count: Int, gold: Bool) {
        if gold || stars >= 6 { return (5, true) }
        return (max(1, stars), false)
    }

    /// - Parameter stars: Optional service rating, where zero means no rating.
    /// - Returns: The earned rating's spoken label, or nil when there is none.
    nonisolated static func scoreLabel(_ stars: Int?) -> String? {
        guard let stars, stars > 0 else { return nil }
        let rating = display(stars: stars, gold: false)
        return accessibilityLabel(count: rating.count, gold: rating.gold)
    }

    /// Bundled asset for one star.
    ///
    /// - Parameter gold: Whether the gold image is wanted.
    /// - Returns: `star_gold` or `star_white` inside `Resources/Stars.xcassets`.
    nonisolated static func assetName(gold: Bool) -> String {
        gold ? "star_gold" : "star_white"
    }

    /// VoiceOver label matching the web's `common.starCount` / `common.goldStarCount`.
    ///
    /// - Parameters:
    ///   - count: Stars drawn.
    ///   - gold: Whether they are gold.
    /// - Returns: For example "1 star", "4 stars" or "5 gold stars".
    nonisolated static func accessibilityLabel(count: Int, gold: Bool) -> String {
        let noun = count == 1 ? "star" : "stars"
        return gold ? "\(count) gold \(noun)" : "\(count) \(noun)"
    }
}
