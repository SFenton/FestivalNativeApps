import FestivalCore
import Foundation

// MARK: - Page anchor constants

/// Constants for the publication refresh page anchor.
private enum PublicationPageAnchor {
    /// The spinner's spoken label, also the anchor's value while the spinner is up.
    static let loadingLabel = "Loading new scores"

    /// Debug-only: XCUITest cannot run VoiceOver, so UI tests simulate where its focus is
    /// when a refresh starts: `FST_UI_TEST_PAGE_ANCHOR=inside` (or `1`) inside the page,
    /// `outside` elsewhere (tab bar, navigation bar). Nil runs the real focus check.
    static let forcedFocusInPage: Bool? = {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["FST_UI_TEST_PAGE_ANCHOR"] {
        case "1", "inside": true
        case "outside": false
        default: nil
        }
        #else
        nil
        #endif
    }()
}

/// The process-wide once-per-publication announcement gate shared by every boundary.
@MainActor
enum PublicationRefreshAnnouncer {
    static var gate = PublicationRefreshAnnouncements()
}
