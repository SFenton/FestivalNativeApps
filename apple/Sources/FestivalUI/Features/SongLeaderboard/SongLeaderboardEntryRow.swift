import CoreGraphics
import Foundation
import FestivalCore
import FestivalDesign

/// Scalable score row shared by the native preview and the paginated Solo chart.
enum SongLeaderboardEntryRow {

    /// Vertical padding of a multi-row card, as the band card (`SongBandPreviewRow`).
    nonisolated static let stackedVerticalPadding: CGFloat = 10
    /// Space between a multi-row card's name and its rank and score line, as the band
    /// card's members and footer.
    nonisolated static let stackedLineSpacing: CGFloat = 8

    /// The name the row shows: the display name, or "Unknown User" without one.
    ///
    /// - Parameter entry: A board row.
    /// - Returns: The visible (and spoken) name.
    nonisolated static func displayName(_ entry: LeaderboardEntry) -> String {
        entry.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown User"
    }

    /// The rank as spoken: "Your rank, 3rd" on the player's own row, so it is not told
    /// apart only by its purple fill and bold text (issue #457, the "Your rank" wording
    /// of rankings rows and pinned footers); otherwise the drawn "#3".
    ///
    /// - Parameters:
    ///   - rank: The row's 1-based rank.
    ///   - isPlayer: The selected player's own row.
    /// - Returns: The rank's accessibility label.
    nonisolated static func spokenRank(_ rank: Int, isPlayer: Bool) -> String {
        isPlayer ? "Your rank, \(RankingFormatting.ordinal(rank))" : "#\(rank.formatted())"
    }

    /// The web's `GOLD_SKEW` (`skewX(-8deg)`) about the badge's vertical centre.
    ///
    /// - Parameter height: Rendered pill height, so the skew pivots on its middle.
    /// - Returns: Affine shear leaning the top edge right, like CSS `skewX(-8deg)`.
    nonisolated static func goldSkew(height: CGFloat) -> CGAffineTransform {
        let shear = tan(8 * CGFloat.pi / 180)
        return CGAffineTransform(a: 1, b: 0, c: -shear, d: 1, tx: shear * height / 2, ty: 0)
    }
}

/// Rounded badge outline, optionally sheared like the web's `GOLD_SKEW`, whose sheared
/// path still fits inside the proposed rect (it is inset horizontally before shearing).
struct GoldSkewBadgeShape {
    /// Apply the -8° shear.
    var skewed: Bool
    /// Inset applied by `strokeBorder`.
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> GoldSkewBadgePath {
        let box = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let radius = max(0, 8 - insetAmount)
        guard skewed, box.width > 0, box.height > 0 else {
            return GoldSkewBadgePath(cgPath: CGPath(
                roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil
            ))
        }
        let shift = tan(8 * CGFloat.pi / 180) * box.height / 2
        let local = CGRect(
            x: shift, y: 0, width: max(0, box.width - 2 * shift), height: box.height
        )
        var transform = SongLeaderboardEntryRow.goldSkew(height: box.height)
            .concatenating(CGAffineTransform(translationX: box.minX, y: box.minY))
        return GoldSkewBadgePath(cgPath: withUnsafePointer(to: &transform) {
            CGPath(roundedRect: local, cornerWidth: radius, cornerHeight: radius, transform: $0)
        })
    }

    func inset(by amount: CGFloat) -> GoldSkewBadgeShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

/// Native geometry returned by the shared badge outline.
struct GoldSkewBadgePath {
    let cgPath: CGPath
    var boundingRect: CGRect { cgPath.boundingBoxOfPath }
}
