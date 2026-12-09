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
    /// iPhone, iPad and iPhone Duo notes for the release after 2611.02.01.
    static let mobile: [ChangelogSection] = [
        ChangelogSection(title: "Songs", items: [
            "Sort by every mode from the website, including Max Score and Last Played, and rows show the value you sorted by.",
            "Songs you haven't scored show song information without a repeated no-score line or intensity meter.",
            "Filters have pinned sections, value summaries, instrument icons and focused sub-pages.",
            "Sort choices follow your profile and the charts available, with clear spoken labels.",
            "Long names and titles end in a one-line ellipsis, and wrap at accessibility text sizes.",
            "At the largest text sizes, filter switches stay on their card and instrument icons grow with the text.",
            "On iPhone and iPhone Duo, Sort and Filter are round glass buttons beside Filter Songs, with clear active states.",
            "Instrument chips line up the same on every row, whether or not the song is in the Item Shop.",
        ]),
        ChangelogSection(title: "Song Details", items: [
            "Paths keeps the song name visible on the inner iPhone Duo display.",
            "The animated artwork returns after you leave a song for a profile.",
        ]),
        ChangelogSection(title: "Suggestions", items: [
            "Suggestions loads further ahead, and fast scrolling never skips a category, even with filters applied.",
            "If you reach the end before more suggestions are ready, a small spinner shows under the list.",
        ]),
        ChangelogSection(title: "Compete", items: [
            "Leaderboards and Rivals opened from the menu stay in the Compete tab on phones.",
            "Wide windows pair each section's cards in two columns.",
        ]),
        ChangelogSection(title: "Leaderboards", items: [
            "Wide leaderboards show each ranking as its own card, and rows with an unknown player line up with the rest.",
            "On iPhone Duo, titles are centred over the board and page buttons line up with Search.",
            "Page numbers always show in full.",
        ]),
        ChangelogSection(title: "Rivals", items: [
            "A new Instrument Rivals section, and section titles stay pinned as you scroll.",
            "Find Rival has native search controls, clearer states and accessible results.",
            "Rivals cards no longer overlap after scrolling.",
        ]),
        ChangelogSection(title: "Bands", items: [
            "Band pages and Player Bands use two columns on iPad in landscape and on an unfolded iPhone Duo.",
        ]),
        ChangelogSection(title: "Item Shop", items: [
            "Official Item Shop links open without losing your place in the app.",
            "On iPhone Duo, Sort, Filter and View sit in the bottom tool row beside the rail.",
        ]),
        ChangelogSection(title: "Profile", items: [
            "On iPhone, your profile picture shows your unread count; tap it for Profile or Notifications.",
            "Your profile opens under Songs from every page, and Back returns you to where you were.",
            "On iPhone Duo, profile charts and cards keep their place when you rotate or fold.",
            "Deselect is smaller so the selected profile name stands out.",
        ]),
        ChangelogSection(title: "Notifications", items: [
            "Notifications you've already seen no longer reappear as unread, and the count goes down as you read.",
            "Notification chips and titles stay in place during fast scrolling.",
        ]),
        ChangelogSection(title: "Settings", items: [
            "Related preferences are grouped into pages, and descriptions wrap in full when the window changes size.",
        ]),
        ChangelogSection(title: "Navigation", items: [
            "On iPhone, page tools such as Sort, Filter and Search sit in the header beside your profile.",
            "On iPhone Duo, the rail shows Menu directly, Back appears only in the rail, and you keep your place as you fold or unfold.",
            "Page titles stay left-aligned and full-sized across iPhone, iPad and iPhone Duo.",
            "The navigation menu uses the system Close button.",
            "Pages that fit on screen no longer scroll or bounce, and the tab bar stays full size on every page.",
        ]),
        ChangelogSection(title: "Accessibility", items: [
            "The Sort direction arrows are easier to tap, read correctly with VoiceOver and crossfade with Reduce Motion.",
        ]),
        ChangelogSection(title: "Performance", items: [
            "Scrolling is smoother and long lists keep up better throughout the app.",
        ]),
        ChangelogSection(title: "General", items: [
            "Filters, sorts and Rank By choices are now remembered when you reopen the app.",
            "Filter and sort sheets share pinned headings and a Reset section, and their buttons stay neutral until you change something.",
            "Cards and lists use a translucent tint and native soft edges under headers and floating controls.",
        ]),
    ]
    #endif
}
