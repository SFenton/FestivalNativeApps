import CoreGraphics
import Foundation
import FestivalCore
import FestivalDesign

/// How Song Detail draws its official Item Shop toolbar action.
///
/// Floating chrome retains the breathing status fill. Horizontal native bars use a
/// titled item; the iPhone Duo vertical rail uses the production `bag` image only.
enum SongDetailShopActionStyle: Equatable, Sendable {
    /// Floating image-only action whose fill breathes in the status colour.
    case breathing
    /// Titled native bar item on a horizontal bar.
    case titledBar
    /// Image-only native item on the vertical rail.
    case railIcon

    /// Chooses the native presentation for floating and bar chrome.
    ///
    /// - Parameters:
    ///   - floating: The action lives in a floating page-tools row.
    ///   - vertical: The action lives in the Duo vertical rail.
    /// - Returns: The presentation used by the native shell.
    static func resolve(floating: Bool, vertical: Bool) -> Self {
        if vertical { return .railIcon }
        return floating ? .breathing : .titledBar
    }
}

/// Decide when Full Rankings' navigation bar should carry the page title (Song Details
/// now uses the native song header scroll-away policy.
enum SongDetailPinnedTitlePolicy {
    /// The hero counts as scrolled away once its title's bottom edge passes the top
    /// of the scroll view.
    ///
    /// The scroll view's coordinate space starts at its frame, below the navigation
    /// bar (measured on iOS 26.5: frame minY 116 =
    /// the bar's bottom, title maxY 49 at rest), so 0 is the bar's lower edge.
    ///
    /// - Parameter titleMaxY: Hero title's bottom edge in `.scrollView` space.
    /// - Returns: True when the pinned nav-bar title should be visible.
    static func isHeroHidden(titleMaxY: CGFloat) -> Bool {
        titleMaxY.isFinite && titleMaxY <= 0
    }
}

/// Load a visible chart's top ten via the same public, publication-aware API as Solo.

/// Columns of Song Detail's instrument cards and Duos/Trios/Quads previews: as many
/// 360 pt columns as fit, at least one; in an iPhone Duo book pose, the gutter on the fold
/// (pattern `hinge-columns`).
enum SongDetailCardColumns {
    /// Narrowest card column.
    static let minimumWidth: CGFloat = 360
    /// Space between columns.
    static let spacing: CGFloat = 12
    /// Space between rows.
    static let rowSpacing: CGFloat = 20
}

extension BandType {
    /// The band size's SF Symbol, shared by Song Details' band Quick Links and the
    /// Songs band score card (`songs-profile-panel`).
    var symbolName: String {
        switch self {
        case .duets: "person.2.fill"
        case .trios: "person.3.fill"
        case .quad: "person.3.sequence.fill"
        }
    }
}
