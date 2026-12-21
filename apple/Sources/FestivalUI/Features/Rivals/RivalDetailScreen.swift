import Foundation
import FestivalAppSupport
import FestivalCore

// MARK: - RivalDetailScreen

/// `/rivals/:rivalId` — themed breakdown of every shared song against one rival.
///
/// Ports the web's `RivalDetailPage`: songs are grouped into the same categories
/// as `categorizeRivalSongs` (Closest Battles, Almost Passed / Slipping Away,
/// Barely Winning / Pulling Forward / Dominating Them), each previewed here and
/// fully browsable via `RivalryScreen`.
///
/// The web learns which combo/leaderboard scope produced the tapped row from
/// React Router `location.state`. Native `AppRoute.rivalDetail` carries the same
/// information directly as a typed `RivalScope?` payload, so this screen (and any
/// other way of reaching this route — deep link, restored state, `DebugLaunchRoute`)
/// always sees the same scope a tap would have stashed. A `nil` scope (no context
/// at all) reads the web's Settings scopes with `allowLiveFallback=true`
/// (`RivalDetailScopes`), like the web's Find Rival.
///
/// The page is titled with the rival's name over the list it belongs to (owner, #604;
/// pattern `page-tools-and-nav-chrome` R23): "Rivals", or the chart's icon and "Lead
/// Rivals" when it was opened from a single-instrument list. The title is the list's
/// first item (``InstrumentPageTitle``, as on All Rivals) and pins to the bar once it
/// scrolls away.
enum RivalDetailScreen {

    // MARK: - Title

    /// The single chart the page's list is about, whose icon leads the subtitle: a
    /// single-instrument song or leaderboard scope (``AllRivalsScreen/titleInstrument(for:)``).
    ///
    /// - Parameter scope: The route's scope, or nil (Find Rival, deep links).
    /// - Returns: The scope's one instrument, or nil.
    nonisolated static func subtitleInstrument(for scope: RivalScope?) -> Instrument? {
        scope.flatMap(AllRivalsScreen.titleInstrument(for:))
    }

    /// The subtitle under the rival's name (owner, #604): "{Instrument} Rivals" for a
    /// single-chart list (song or leaderboard rivals alike, like Android and Windows),
    /// else "Rivals" (Common, Combo, Pro Drums Family, no scope).
    ///
    /// - Parameter scope: The route's scope, or nil.
    /// - Returns: e.g. "Lead Rivals" or "Rivals".
    nonisolated static func subtitle(for scope: RivalScope?) -> String {
        subtitleInstrument(for: scope).map { "\($0.label) Rivals" } ?? "Rivals"
    }

}
