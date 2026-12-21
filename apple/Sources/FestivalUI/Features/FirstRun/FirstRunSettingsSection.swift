import FestivalCore

// MARK: - Settings section

/// The Settings "First Run Guides" section: one "Show" row per registered page that replays its
/// *entire* slide catalog, ignoring gates and seen-state — ported from the web's
/// `useFirstRunReplay`/`getAllSlides` pair used by `SettingsPage.tsx`.
///
/// Self-contained so the Settings lane only needs to add one call site inside
/// `SettingsScreen.swift`; this file owns its own state and sheet presentation.
enum FirstRunSettingsSection {
    /// Row order of the web Settings page (`SettingsPage.tsx:756-810`), which lists Statistics
    /// and Suggestions before Score History.
    static let settingsOrder: [FirstRunPageKey] = [
        .songs, .songInfo, .statistics, .suggestions, .playerHistory,
        .leaderboards, .compete, .rivals, .shop,
    ]

    /// Row label: the page's ``FirstRunPageKey/guideTitle``, the same title its replayed guide
    /// shows in the navigation bar.
    ///
    /// - Parameter page: Registered page.
    /// - Returns: Title Case row label.
    static func rowLabel(_ page: FirstRunPageKey) -> String {
        page.guideTitle
    }
}
