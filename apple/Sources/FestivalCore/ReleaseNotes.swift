import Foundation

// MARK: - Hardcoded release notes

/// The notes the in-app "What's New" sheet shows, written by hand for each release.
///
/// Owner decision (2026-12-07): the Apple apps no longer bundle a build-generated
/// `WhatsNew.json` or choose TestFlight-only notes at run time. The sheet shows this list on
/// every install until a later release reads it from the service. Edit it with each App Store
/// release: a changed list changes ``Changelog/currentHash``, so the sheet presents once
/// again. App Store and TestFlight text still come from `Release-Note` commit trailers
/// (`.agents/workflow/release-machine.md`).
public enum ReleaseNotes {
    /// The current release's notes, by page category in `versioning.CATEGORIES` order.
    public static let entries: [ChangelogEntry] = {
        #if os(macOS)
        [ChangelogEntry(sections: [
            ChangelogSection(title: "", items: ["The first release of Festival Score Tracker for Mac."]),
        ])]
        #else
        [ChangelogEntry(sections: mobile)]
        #endif
    }()

    #if !os(macOS)
    /// iPhone, iPad and iPhone Duo notes for the release after 2612.14.01.
    static let mobile: [ChangelogSection] = [
        ChangelogSection(title: "Songs", items: [
            "Songs now displays total and filtered song counts in the header with animated updates while filtering or refreshing.",
            "Fixed the Songs filter row and Search bar staying oversized on iPhone Duo after unfolding or rotating to landscape.",
        ]),
        ChangelogSection(title: "Song Details", items: [
            "Removed the empty top gap on iPhone Duo song pages while the song header is at rest.",
        ]),
        ChangelogSection(title: "Rivals", items: [
            "All Rivals now groups rivals into sticky Ahead and Behind sections with Quick Links and capitalized chips.",
            "Rivals song cards now give your and your rival's rank chips equal single-line widths, sitting side by side when space allows and stacking cleanly otherwise.",
        ]),
        ChangelogSection(title: "Navigation", items: [
            "Leaderboards and Rivals from the menu now open directly under Compete; songs from Suggestions or Compete open straight to Song Info with Back returning where you came from.",
            "Rival Detail, Rivalry, All Rivals, Full Rankings and split-pane song leaderboards now show their icon, title and subtitle in the navigation bar instead of repeating the header.",
            "On iPhone Duo in unfolded portrait, page tools and the Songs filter row sit beneath the navigation bar with Liquid Glass buttons and a full-width scroll-edge fade.",
            "Page tools such as View Profile now clear immediately when navigating back instead of lingering.",
            "Filter and Sort modal sub-pages now use a compact chevron-only Back button.",
        ]),
        ChangelogSection(title: "General", items: [
            "iPad portrait and unfolded iPhone Duo portrait now match landscape with a consistent two-column layout.",
            "Eliminated false \"Scores Updating\", \"Refreshing Scores\" and \"not signed\" banners across Songs, Song Paths, Bands and Rivals, with improved service resilience.",
        ]),
    ]
    #endif
}
