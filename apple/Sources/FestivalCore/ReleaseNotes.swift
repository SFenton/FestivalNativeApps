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
    /// iPhone, iPad and iPhone Duo notes for the release after 2612.09.01.
    static let mobile: [ChangelogSection] = [
        ChangelogSection(title: "Songs", items: [
            "Filter and Sort controls stay in place while Songs loads instead of shifting as results arrive.",
        ]),
        ChangelogSection(title: "Statistics", items: [
            "Percentile badges on Statistics no longer break \"Top 10%\" onto two lines.",
        ]),
        ChangelogSection(title: "Settings", items: [
            "Removed the redundant Quick Links button from Settings.",
        ]),
        ChangelogSection(title: "First Run", items: [
            "Rebuilt the First Run guides to fit iPhone, iPad and iPhone Duo poses, with swipe navigation that follows your finger.",
            "Guides hide Back on the first page and Forward on the last.",
            "Added interactive native demos across Songs, Song Info, Statistics, Suggestions, Compete, Leaderboards, Rivals, Item Shop and Score History.",
            "First Run guides keep titles, charts, score examples and navigation demos readable at the largest accessibility text sizes.",
        ]),
        ChangelogSection(title: "Navigation", items: [
            "Page tools such as Sort, Filter, Quick Links and View now share a unified action row at the top on iPhone and compact iPad, and at the bottom on regular iPad and iPhone Duo.",
            "Action row buttons adapt between icon-and-label pills and compact circles as available space changes, with smooth scroll-edge fades.",
            "Page controls appear in sync with loaded content and stay visible behind sheets and the menu.",
        ]),
        ChangelogSection(title: "Performance", items: [
            "What's New scrolls smoothly at 120 Hz with lower memory use.",
        ]),
        ChangelogSection(title: "General", items: [
            "Animated background artwork now resumes smoothly after you dismiss a sheet or guide.",
            "The Item Shop toolbar button icon now fills its circular glass button cleanly.",
        ]),
    ]
    #endif
}
