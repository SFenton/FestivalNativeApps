import Foundation
import FestivalCore

// MARK: - PlayerBandsPreviewSection

/// The player profile's inline "{name}'s Bands" section (issue #312), porting the web
/// client's `buildPlayerBandsItems`
/// (`FortniteFestivalWeb/src/pages/player/components/PlayerBandsSection.tsx`): a section
/// title with View All, then Duos, Trios and Quads, each one card of up to six band rows
/// ending with the purple "View All Bands (N)" when the group has more (owner #596), or a
/// "No Bands Yet" card when empty.
///
/// The section loads on its own (``FestivalSession/playerBandsPreview(accountId:)``,
/// three keyless player-bands reads), so the rest of the profile never waits for it:
/// HIG Loading, "Keep it usable while loading". A failure stays inside the section with
/// its own Retry (HIG Writing, "Show errors as close to the problem as possible").
enum PlayerBandsPreviewSection {

    /// The preview read's states.
    enum Phase {
        case loading
        case failed(ServiceIssue)
        case loaded(PlayerBandsPreview)
    }

    // MARK: - Groups

    /// The group's "View All Bands (N)" label.
    ///
    /// - Parameter group: The previewed band group.
    /// - Returns: The visible label with the group's total.
    static func viewAllTitle(_ group: PlayerBandsPreview.Group) -> String {
        ViewAllCta.bands(count: group.totalCount)
    }

}
