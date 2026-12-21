import FestivalAppSupport
import FestivalCore

// MARK: - Window routes

/// What an iPad "Open in New Window" request opens (`WindowGroup(for:)` value, so it
/// is `Codable` and survives window restoration). Only stable identifiers travel: a
/// song window looks its song up in the shared session's catalogue.
///
/// HIG Windows: "Consider offering a context-menu or File-menu command to view content
/// in a new window"; "Choose the right moment to open a new window ... avoid it as
/// default behavior" — the app never opens one by itself.
public enum FestivalWindowRoute: Codable, Hashable, Sendable {
    /// Song Detail for a catalogue song id.
    case song(songId: String)
    /// A player's profile.
    case player(accountId: String, displayName: String?)

    /// The destination the window opens on.
    var section: FestivalSection {
        switch self {
        case .song: .songs
        case .player: .leaderboards
        }
    }

    /// The route pushed at launch, when it needs no lookup (players).
    var immediateRoute: AppRoute? {
        switch self {
        case .song: nil
        case let .player(accountId, displayName): .player(accountId: accountId, displayName: displayName)
        }
    }
}
