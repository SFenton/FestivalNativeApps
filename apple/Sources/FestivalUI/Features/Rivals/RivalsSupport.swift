import CoreGraphics
import Foundation
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - Load state

/// Explicit loading/loaded/failed state for one independently fetched Rivals section.
///
/// Each instrument/scope section owns its own instance (rather than the whole
/// page sharing one), mirroring the web's per-instrument `useQueries` — one
/// slow or failed instrument never blocks the others from rendering.
enum RivalsLoadState<Value> {
    case loading
    case loaded(Value)
    case failed(ServiceIssue)
}

// MARK: - Rival row copy

/// The words on a hub rival row, shared by the native renderers: the pairing
/// of "ahead" with `behindCount` (and "behind" with `aheadCount`) lives here once.
struct RivalRowCopy: Equatable, Sendable {
    /// Display name, "Unknown Player" when the service sent none.
    let name: String
    /// The rival's `behindCount` (shown as the "ahead" pill).
    let behindCount: Int
    /// The rival's `aheadCount` (shown as the "behind" pill).
    let aheadCount: Int

    /// Creates the copy.
    ///
    /// - Parameters:
    ///   - name: The rival's display name, if known.
    ///   - behindCount: The wire payload's `behindCount`.
    ///   - aheadCount: The wire payload's `aheadCount`.
    init(name: String?, behindCount: Int, aheadCount: Int) {
        self.name = name ?? "Unknown Player"
        self.behindCount = behindCount
        self.aheadCount = aheadCount
    }

    /// The green pill, e.g. "12 Ahead".
    var aheadPill: String { "\(behindCount) Ahead" }
    /// The red pill, e.g. "3 Behind".
    var behindPill: String { "\(aheadCount) Behind" }
    /// The row's single VoiceOver label.
    var accessibilityLabel: String { "\(name), \(behindCount) songs ahead, \(aheadCount) songs behind" }
}

// MARK: - Equal-width standing pill sizing

/// Shared single-line chip-width benchmark across all rows in a Rivals card or page so
/// every player/rival standing pill renders at the same width and row layout.
struct RivalPillWidthBenchmark: Equatable, Sendable {
    /// Widest player pill sample text in scope (for example `"#888 SFentonX"`).
    let playerSample: String
    /// Widest rival pill sample text in scope (for example `"#888 Fixture Rival Golf"`).
    let rivalSample: String

    /// Builds a benchmark from song comparisons sharing the same player and rival.
    ///
    /// - Parameters:
    ///   - playerName: Selected player's display name.
    ///   - rivalName: Rival's display name.
    ///   - songs: Comparisons whose maximum ranks size the pills across every row and card.
    init(playerName: String, rivalName: String, songs: [RivalSongComparison]) {
        self.init(
            playerName: playerName,
            rivalName: rivalName,
            maxUserRank: songs.map(\.userRank).max() ?? 1,
            maxRivalRank: songs.map(\.rivalRank).max() ?? 1
        )
    }

    /// Builds a benchmark from explicit maximum ranks.
    ///
    /// - Parameters:
    ///   - playerName: Selected player's display name.
    ///   - rivalName: Rival's display name.
    ///   - maxUserRank: Largest player rank in scope.
    ///   - maxRivalRank: Largest rival rank in scope.
    init(playerName: String, rivalName: String, maxUserRank: Int, maxRivalRank: Int) {
        self.playerSample = Self.sample(maxRank: maxUserRank, name: playerName)
        self.rivalSample = Self.sample(maxRank: maxRivalRank, name: rivalName)
    }

    /// Shared benchmark across every rotating category in the First Run Head-to-Head demo.
    static var firstRunHeadToHead: RivalPillWidthBenchmark {
        let ranks = FirstRunDemoPool.rivalDetailCategories.flatMap(\.ranks)
        return RivalPillWidthBenchmark(
            playerName: "You",
            rivalName: FirstRunRivalDemoCopy.headToHeadRival,
            maxUserRank: ranks.map(\.userRank).max() ?? 1,
            maxRivalRank: ranks.map(\.rivalRank).max() ?? 1
        )
    }

    private static func sample(maxRank: Int, name: String) -> String {
        let digits = max(1, String(max(0, maxRank)).count)
        return "#\(String(repeating: "8", count: digits)) \(name)"
    }
}

// MARK: - Rival song standing

/// Who leads one shared song, from ``RivalSongComparison/rankDelta`` (positive: the player
/// has the better rank).
enum RivalSongStanding: Equatable {
    case playerAhead
    case rivalAhead
    case tied

    /// Classify a rank delta.
    ///
    /// - Parameter rankDelta: The comparison's `rankDelta`.
    init(rankDelta: Int) {
        self = rankDelta > 0 ? .playerAhead : (rankDelta < 0 ? .rivalAhead : .tied)
    }

    /// Pill tint for the player's side: green when ahead, red when behind, neutral when tied.
    var playerTint: BrandColor {
        switch self {
        case .playerAhead: BrandTokens.statusGreen
        case .rivalAhead: BrandTokens.statusRed
        case .tied: FestivalText.primary
        }
    }

    /// Pill tint for the rival's side, the mirror of ``playerTint``.
    var rivalTint: BrandColor {
        switch self {
        case .playerAhead: BrandTokens.statusRed
        case .rivalAhead: BrandTokens.statusGreen
        case .tied: FestivalText.primary
        }
    }

    /// Spoken leader phrase for the row's VoiceOver label.
    ///
    /// - Parameter rivalName: Rival display name.
    /// - Returns: "you lead", "<rival> leads" or "tied".
    func spokenLeader(rivalName: String) -> String {
        switch self {
        case .playerAhead: "you lead"
        case .rivalAhead: "\(rivalName) leads"
        case .tied: "tied"
        }
    }
}

// MARK: - Rival song row content

/// Flat row content comparing one shared song between the player and a rival
/// (pattern `rival-rows`): Rival Detail category cards, Rivalry and the Duo category cards.
///
/// The leading column shows the song's album art (the shared ``ArtworkTile``), above the
/// instrument icon when there is one; the column is vertically centred, so art alone sits
/// in the middle of the row (owner, #558). The bottom line is the player's and the rival's
/// "#rank Name" as status pills, green for the side that leads and red for the
/// side behind (agent decision #558, rival-rows R3).
enum RivalSongRowContent {
    /// Album art edge, the native song rows' 44 pt (Songs, Suggestions, Search).
    static let artSize: CGFloat = 44

    /// The row's single VoiceOver label: song, instrument, both ranks and who leads.
    ///
    /// The instrument is spoken, like the web icon's alt text, because a combo scope lists one
    /// song once per instrument (#444); an unknown chart is left out.
    ///
    /// - Parameters:
    ///   - song: The comparison.
    ///   - rivalName: Rival display name.
    /// - Returns: For example "Song, Lead, you rank 12, Rival ranks 13, you lead".
    nonisolated static func accessibilityLabel(for song: RivalSongComparison, rivalName: String) -> String {
        let instrumentPart = Instrument(rawValue: song.instrument).map { ", \($0.label)" } ?? ""
        return "\(song.title ?? song.songId)\(instrumentPart), you rank \(song.userRank), "
            + "\(rivalName) ranks \(song.rivalRank), "
            + RivalSongStanding(rankDelta: song.rankDelta).spokenLeader(rivalName: rivalName)
    }
}

/// Text colours for the rivals status tints.
///
/// `BrandTokens.statusRed` (198, 40, 40) as caption text on the dark cards measured
/// 2.6–3.0:1 rendered on iPad (the audit's "behind" pills and rank-drop deltas), below
/// WCAG AA 4.5:1 for small text (HIG Accessibility). The red pill keeps its tinted fill
/// and stroke; only its text uses a lighter red (≈ 6.5:1). Green already passes.
enum RivalStatusText {
    /// Lighter red for text on dark surfaces.
    static let red = BrandColor(red: 1.0, green: 0.45, blue: 0.45)

    /// The readable text colour for a status tint.
    ///
    /// - Parameter tint: A status tint (or any other colour, returned unchanged).
    /// - Returns: ``red`` for `BrandTokens.statusRed`, else `tint`.
    static func readable(_ tint: BrandColor) -> BrandColor {
        tint == BrandTokens.statusRed ? red : tint
    }
}
