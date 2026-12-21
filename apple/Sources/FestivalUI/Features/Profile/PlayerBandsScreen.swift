import Foundation
import FestivalAppSupport
import FestivalCore

// MARK: - Row

/// One player-band card: member names with their instrument icons and appearance
/// count, matching the web client's `PlayerBandCard` (`frostedCard`).
///
/// Player Bands draws it on the shared row card with an in-card chevron, like the
/// leaderboard rows beside the pager (issue #319). The profile's inline bands section
/// (issue #312) puts each group's rows in one flush ``FestivalGlassSection``, where
/// ``EnvironmentValues/festivalGroupedRow`` drops the row's own card (owner #596), like
/// Song Detail's band previews (``SongBandPreviewRow``).
/// Global search (issue #320) shows the same card with an `open` action, because a
/// result closes Search before the band page pushes on the section stack.
enum PlayerBandRow {

    /// One spoken label for a band card: its members and shared song count.
    ///
    /// - Parameter entry: Player band row.
    /// - Returns: For example "A + B, 12 songs together".
    static func spokenLabel(_ entry: PlayerBandEntry) -> String {
        let members = entry.membersLabel.isEmpty ? "Band" : entry.membersLabel
        return "\(members), \(entry.appearanceCount.formatted()) songs together"
    }
}
