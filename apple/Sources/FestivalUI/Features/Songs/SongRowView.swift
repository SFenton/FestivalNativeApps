import CoreGraphics
import Foundation
import FestivalCore
import FestivalDesign

// MARK: - Item Shop decoration

/// The Item Shop list's decoration of the shared Song row (web `ShopPage` renders the
/// Songs `SongRow` with `externalHref` and the red/gold `shopHighlight*` flags).
///
/// The row keeps the Songs surface, art and marquee title/artist line; Shop replaces
/// the profile/score area with its own trailing badge, bag slot and Detail chevron.
struct SongRowShopOffer: Equatable {
    /// Effective New / Leaving Tomorrow badge after Hide Shop / highlighting settings.
    let highlight: ShopHighlight?
    /// A catalogue match opens Song Detail, so the row shows a trailing chevron.
    let navigable: Bool
    /// Leave room for the official bag link the Shop overlays as a sibling action.
    let reservesBag: Bool

    /// Row border pulse: gold for New, red for Leaving Tomorrow, none for a plain
    /// offer (the web passes only the red/gold flags to Shop rows).
    var pulseTone: ShopStatusTone? {
        highlight.map(ShopStatusTone.init(highlight:))
    }
}

/// Resolves which song and decoration one Item Shop offer renders with.
enum ShopRowPolicy {
    /// One Shop list row's inputs for the shared ``SongRowView``.
    struct Row: Equatable {
        /// Catalogue song when matched, otherwise a display-only offer song.
        let song: Song
        /// Matched catalogue song for the in-app Detail link; nil means bag only.
        let detailSong: Song?
        /// Shop-only trailing content and border.
        let decoration: SongRowShopOffer
    }

    /// Pair an offer with its catalogue song and effective Shop highlight.
    ///
    /// - Parameters:
    ///   - offer: Validated public Shop offer.
    ///   - catalogue: Current catalogue songs by ID (empty when that read failed).
    ///   - hidden: The Hide Item Shop setting.
    ///   - highlightingDisabled: The disable-highlighting setting.
    ///   - reservesBag: Whether the bag overlays the row (not at accessibility sizes).
    /// - Returns: The song to draw, the optional Detail target and the decoration.
    static func row(
        for offer: ShopSong, catalogue: [String: Song],
        hidden: Bool, highlightingDisabled: Bool, reservesBag: Bool
    ) -> Row {
        let match = catalogue[offer.songId]
        return Row(
            song: match ?? Song(shopOffer: offer),
            detailSong: match,
            decoration: SongRowShopOffer(
                highlight: ShopPresentationPolicy.highlight(
                    for: offer, hidden: hidden, highlightingDisabled: highlightingDisabled
                ),
                navigable: match != nil,
                reservesBag: reservesBag
            )
        )
    }
}

/// The Item Shop's only visible status glyph: the red Leaving Tomorrow clock circle
/// (web `SongRow` `leavingCircleMobile`, `IoTimerOutline`). Callers add its label and ID.
enum ShopLeavingIndicator {
    static let minimumSide: CGFloat = 30
}
