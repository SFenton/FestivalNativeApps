import Foundation
import FestivalAppSupport
import FestivalCore

// MARK: - RivalryScreen

/// `/rivals/:rivalId/rivalry?mode=` — full song list for one `RivalCategorization`
/// bucket (e.g. "Closest Battles"), reached from a `RivalDetailScreen` category's "View All".
///
/// `scope` is forwarded unchanged from the `.rivalDetail` push that reached this
/// screen (native `AppRoute` carries it directly; there is no bridge to re-stash).
///
/// The page is one flat list of songs, so it offers no Quick Links: a chooser with
/// one entry per row only repeats the list (owner, #545; pattern `quick-links` R3).
///
/// The page is titled with the section over the rival's name (owner, #604; pattern
/// `page-tools-and-nav-chrome` R23), as the list's first item (``InstrumentPageTitle``,
/// like Rival Detail and All Rivals), and that title pins to the bar once it scrolls away.
enum RivalryScreen {

    /// Section names by `RivalCategory.key`; `nonisolated` so ``title(for:)`` (also read by the UIKit port) can use it.
    private nonisolated static let modeTitles: [String: String] = [
        "closest_battles": "Closest Battles",
        "almost_passed": "Almost Passed",
        "slipping_away": "Slipping Away",
        "barely_winning": "Barely Winning",
        "pulling_forward": "Pulling Forward",
        "dominating_them": "Dominating Them",
    ]

    // MARK: - Title

    /// The page title: the section, e.g. "Closest Battles".
    ///
    /// - Parameter mode: `RivalCategory.key` from the route.
    /// - Returns: The section's name, or "Rivalry" for an unknown key.
    nonisolated static func title(for mode: String) -> String {
        modeTitles[mode] ?? "Rivalry"
    }

    /// The subtitle under the section (owner, #604): the rival's name, "Rival" until
    /// it is known.
    ///
    /// - Parameter rivalName: The rival's display name, if known.
    /// - Returns: The name, or "Rival".
    nonisolated static func subtitle(rivalName: String?) -> String {
        rivalName ?? "Rival"
    }

}
