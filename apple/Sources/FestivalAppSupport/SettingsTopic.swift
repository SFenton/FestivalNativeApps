import Foundation
import FestivalCore

// MARK: - Settings topics

/// A Settings group with its own `AppRoute.settingsTopic` page. UIKit topic rows push in
/// compact windows and select detail in a split. The SwiftUI Settings window keeps its
/// own toolbar panes. Licenses keeps its `AppRoute.licenses` page.
package enum SettingsTopic: String, CaseIterable, Identifiable, Hashable, Sendable {
    /// General app preferences and feedback.
    case appSettings
    /// Sync, cellular data, and sync storage settings.
    case syncSettings
    /// CHOpt display, column order and invalid-score filtering.
    case scoreAndPath
    /// Ranking options for Leaderboards.
    case leaderboard
    /// Song Row Visual Order (drag to reorder); listed while Independent Visual Order is on.
    case songRowOrder
    /// CHOpt Path Default View and the draggable text-path column order.
    case paths
    /// The app's accessibility overrides.
    case accessibility
    /// Hide Item Shop and Highlight Shop Items.
    case itemShop
    /// Which instruments show throughout the app.
    case instruments
    /// Which score fields song rows show.
    case metadata
    /// App, build and service versions, and What's New.
    case version
    /// Live service status and the last publication.
    case serviceInfo
    /// First-run guide replays.
    case firstRun
    /// The privacy policy, inline in the pane (a sheet everywhere else).
    case privacyPolicy

    package var id: Self { self }

    /// The chevron row's title: the section title of the single long page.
    package var rowTitle: String {
        switch self {
        case .appSettings: "App Settings"
        case .syncSettings: "Sync Settings"
        case .scoreAndPath: "Score and Path"
        case .leaderboard: "Leaderboard"
        case .songRowOrder: "Song Row Visual Order"
        case .paths: "CHOpt Paths"
        case .accessibility: "Accessibility"
        case .itemShop: "Item Shop"
        case .instruments: "Show Instruments"
        case .metadata: "Show Instrument Metadata"
        case .version: "Festival Score Tracker Version"
        case .serviceInfo: ServiceInfoText.title
        case .firstRun: "First Run Guides"
        case .privacyPolicy: "Privacy Policy"
        }
    }

    /// The open page's navigation title: the row title, shortened where a half pane's
    /// large title would truncate.
    package var pageTitle: String {
        switch self {
        case .version: "Version"
        case .metadata: "Instrument Metadata"
        default: rowTitle
        }
    }

    /// The chevron row's description and accessibility hint. The open page shows only
    /// its pane title and any page-specific note.
    package var subtitle: String {
        switch self {
        case .appSettings: "General Festival Score Tracker app settings."
        case .syncSettings: "Change how and when Festival Score Tracker syncs its data."
        case .scoreAndPath: "Choose how CHOpt paths open and how invalid scores are filtered."
        case .leaderboard: "Ranking options for the Leaderboards pages."
        case .songRowOrder:
            "When filtering to a single instrument in the song list, extra metadata is "
                + "displayed. Choose the order it appears in on the bottom row."
        case .paths: "How optimal Overdrive paths open on a song's Paths page."
        case .accessibility: "App overrides for motion, artwork, contrast and transparency."
        case .itemShop: "Control how Item Shop availability is displayed."
        case .instruments: "Choose which instruments to display throughout the app."
        case .metadata: "Choose which score fields appear on song rows."
        case .version: "Festival Score Tracker information to help with debugging."
        case .serviceInfo: ServiceInfoText.hint
        case .firstRun: "Re-visit the first run experience for each page."
        case .privacyPolicy: "How Festival Score Tracker handles your information."
        }
    }

    /// The chevron row's accessibility identifier. Privacy Policy keeps the identifier of
    /// its single-page row, which opens the same policy as a sheet.
    package var accessibilityIdentifier: String {
        self == .privacyPolicy ? "fst.settings.privacy-policy" : "fst.settings.topic.\(rawValue)"
    }

    /// Whether the list/detail list shows this topic's row: Song Row Visual Order only
    /// while Enable Independent Song Row Visual Order is on (web `SettingsPage`'s
    /// collapse). A topic open on the right whose row leaves the list closes back to the
    /// placeholder (pattern `split-panes` R6, issue #372).
    ///
    /// - Parameter independentVisualOrder: `fst.settings.enableVisualOrder`.
    /// - Returns: True when the row is listed.
    package func isListed(independentVisualOrder: Bool) -> Bool {
        self != .songRowOrder || independentVisualOrder
    }

    /// Whether the row sits inside the App Settings card (beside the toggles it belongs
    /// to) rather than standing alone like the Licenses link.
    package var isAppSettingsRow: Bool {
        self == .songRowOrder || self == .paths
    }
}
