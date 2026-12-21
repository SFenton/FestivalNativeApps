import FestivalCore
import Foundation

// MARK: - Pinned bar title

/// The bar's principal item on a page with an ``InstrumentPageTitle`` heading: the
/// pinned title while the heading is scrolled away, otherwise an empty, unspoken
/// placeholder.
///
/// Built only while shown: a hidden (opacity 0) copy was still audited, and its icon
/// failed Dynamic Type on Song Leaderboard. Until then the placeholder holds the slot,
/// so the bar does not fall back to `navigationTitle` above the in-list title (issue
/// #93). Callers skip it on the iPhone Duo vertical bar, where iOS 27 minimizes the
/// top navigation bar on scroll, so the system title stays (pattern
/// `page-tools-and-nav-chrome` R14; only song pages keep that bar, #363).
enum InstrumentPageTitleToolbarItem {

    /// Whether a page whose top bar minimizes on scroll (Full Rankings, All Rivals) may
    /// pin its title in this chrome: not on the iPhone Duo vertical bar, where the
    /// system title stays instead (pattern `page-tools-and-nav-chrome` R14). Song
    /// pages keep their top bar (#363) and do not ask.
    ///
    /// - Parameter chrome: The section chrome the page is shown in.
    /// - Returns: False on the vertical bar, true otherwise.
    nonisolated static func pinsTitle(in chrome: DeviceLayout.SectionChrome) -> Bool {
        !chrome.isVerticalBar
    }

}
