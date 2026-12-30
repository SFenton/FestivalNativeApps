import Foundation
import FestivalCore

// MARK: - Row presentation

/// What the selected profile puts under a Songs row's title.
enum SongRowProfileContent {
    /// Nothing (anonymous, or a band with nothing to show).
    case none
    /// Per-chart status chips.
    case chips([SongInstrumentBadge])
    /// The one-line selected-chart summary (``SongProfileSummary``).
    case summary(player: SelectedPlayerIdentity, chart: Instrument?, chartAvailable: Bool, score: PlayerScore?, state: SelectedPlayerLoadState)
    /// "Loading <band>'s scores".
    case bandLoading(String)
    /// "Band scores unavailable".
    case bandFailed
    /// The band's score pills.
    case bandFields([SongMetadataField])
}

/// The decisions behind one Songs row (``SongRowView``): which score data applies, which
/// profile content shows and what the indicator says. Shared by the SwiftUI row and the
/// UIKit port, so both read the same score-index provenance rules.
@MainActor
struct SongRowPresentation {
    let song: Song
    let instrument: Instrument?
    let session: FestivalSession
    let profileChart: Instrument?
    let catalogueObservation: Int?
    let metadata: SongMetadataVisibility
    let invalidScoreLeeway: Double?
    let overThresholdCharts: Set<Instrument>
    let showInstrumentIcons: Bool
    let visibleInstruments: Set<Instrument>
    let currentSeason: Int?
    let isShopRow: Bool
    /// Score-field order (``MetadataField/songRowOrder(independent:saved:)``).
    let fieldOrder: [MetadataField]
    /// Effective, provenance-safe sort; saved paused choices never reorder a row.
    var sortMode: SongSortMode = .title
    /// Review-only guides use the catalogue and artwork, not the selected identity.
    var showsProfile = true

    var selectedPlayer: SelectedPlayerIdentity? { showsProfile ? session.selectedPlayer : nil }
    var selectedBand: SelectedBandIdentity? { showsProfile ? session.selectedBand : nil }

    /// The selected player's score index is available and matches these Songs rows.
    var scoreDataCurrent: Bool { showsProfile && session.hasCurrentPlayerScores(forCatalogue: catalogueObservation) }

    /// The selected band's index is available and matches these Songs rows.
    var bandScoreDataCurrent: Bool { showsProfile && session.hasCurrentBandScores(forCatalogue: catalogueObservation) }

    /// The selected band's fields for this song on a plain row, or nil without a current,
    /// positive band score.
    var bandFields: [SongMetadataField]? {
        guard selectedBand != nil, bandScoreDataCurrent,
              let entry = session.selectedBandScores[song.songId], entry.score > 0,
              let fields = try? SongProfileCardPolicy.bandFields(
                    for: entry, currentSeason: currentSeason, visibility: metadata,
                    sortMode: sortMode
              ), !fields.isEmpty else { return nil }
        return SongRowFieldOrder.order(
              fields, settingsOrder: fieldOrder, sortMode: sortMode
        )
    }

    /// Whether the row shows per-chart status chips instead of score text.
    var usesInstrumentChips: Bool {
        SongInstrumentStatusPolicy.showsChips(
            hasSelectedPlayer: selectedPlayer != nil, scoresAvailable: scoreDataCurrent,
            iconsEnabled: showInstrumentIcons, instrumentFilter: instrument, visibleInstruments: visibleInstruments
        )
    }

    /// The selected player's scores for this song as the row shows them: raw, or with
    /// Filter Invalid Scores applied.
    var playerScores: SongEffectiveScores {
        guard showsProfile, scoreDataCurrent else { return SongEffectiveScores(scores: [:]) }
        let raw = session.selectedPlayerScores[song.songId] ?? [:]
        guard let invalidScoreLeeway, !raw.isEmpty else { return SongEffectiveScores(scores: raw) }
        return InvalidScorePolicy.resolve(raw, song: song, leeway: invalidScoreLeeway, overThreshold: overThresholdCharts)
    }

    /// The invalid-score indicator's tone and alert, only for a selected player's current
    /// scores on a Songs row.
    var invalidScoreWarning: InvalidScoreWarning? {
        guard invalidScoreLeeway != nil, !isShopRow, selectedPlayer != nil,
              selectedBand == nil, scoreDataCurrent else { return nil }
        return InvalidScoreWarning.make(
            songTitle: song.title, reasons: playerScores.reasons,
            instrumentFilter: instrument, visibleInstruments: visibleInstruments
        )
    }

    /// The selected chart's positive score, when the row shows score metadata.
    var structuredScore: (chart: Instrument, score: PlayerScore)? {
        guard !usesInstrumentChips, scoreDataCurrent, let chart = profileChart, song.supports(chart),
              let score = playerScores.scores[chart], score.score > 0 else { return nil }
        return (chart, score)
    }

    /// The structured score's ordered fields (or the projection's failure).
    var structuredFields: Result<[SongMetadataField], Error>? {
        let latest = sortMode == .lastPlayed && instrument == nil && scoreDataCurrent
            ? SongSortScores(
                chart: nil,
                visible: Instrument.allCases.filter(visibleInstruments.contains),
                index: [song.songId: playerScores.scores]
            ).latestPlayed(song.songId)
            : nil
        if let structuredScore {
            return Result {
                let fields = try SongProfileCardPolicy.fields(
                    for: structuredScore.score, chart: structuredScore.chart,
                    song: song, currentSeason: currentSeason, visibility: metadata,
                    sortMode: sortMode, latestPlayed: latest
                )
                return SongRowFieldOrder.order(
                    fields, settingsOrder: fieldOrder, sortMode: sortMode
                )
            }
        }
        guard let latest else { return nil }
        return .success(SongRowFieldOrder.order(
            [.lastPlayedChart(
                SongProfileCardPolicy.lastPlayedText(latest.1), latest.0
            )],
            settingsOrder: fieldOrder, sortMode: sortMode
        ))
    }

    /// "artist · year · duration".
    var subtitle: String {
        var subtitle = song.artist
        if let year = song.year, year != 0 { subtitle += " · \(year)" }
        if let duration = song.formattedDuration { subtitle += " · \(duration)" }
        return subtitle
    }

    /// What goes under the title for the selected player or band.
    var profileContent: SongRowProfileContent {
        // Scores show only beside songs whose publication is known (Songs, not Shop), so a row that will never show them
        // must not promise them with a "Loading scores" line that then vanishes.
        guard catalogueObservation != nil else { return .none }
        if let selected = selectedPlayer {
            if session.playerLoadState == .available && !scoreDataCurrent { return .none }
            if usesInstrumentChips {
                return .chips(SongInstrumentStatusPolicy.badges(
                    for: song, visibleInstruments: visibleInstruments, scores: playerScores.scores
                ))
            }
            if session.playerLoadState == .available,
               let chart = profileChart,
               (!song.supports(chart) || (playerScores.scores[chart]?.score ?? 0) <= 0) {
                return .none
            }
            return .summary(
                player: selected, chart: profileChart, chartAvailable: profileChart.map(song.supports) ?? false,
                score: scoreDataCurrent ? profileChart.flatMap { playerScores.scores[$0] } : nil,
                state: session.playerLoadState
            )
        }
        if let band = selectedBand {
            switch session.bandLoadState {
            case .loading: return .bandLoading(band.displayName)
            case .failed: return .bandFailed
            case .available where !bandScoreDataCurrent: return .none
            case .available, .none, .syncing:
                if let bandFields { return .bandFields(bandFields) }
                return .none
            }
        }
        return .none
    }
}

// MARK: - Summary text

/// The words of ``SongProfileSummary`` as plain values, so the UIKit row says the same.
enum SongProfileSummaryText {
    /// One summary line.
    struct Line: Equatable {
        let text: String
        /// Gold (a warning) instead of white.
        let gold: Bool
        /// SF Symbol name when the line is a status label.
        let symbol: String?
    }

    /// The line for a player's state on a row.
    ///
    /// - Parameters:
    ///   - player: The selected player.
    ///   - chart: The row's chart.
    ///   - chartAvailable: The song charts it.
    ///   - score: The effective score, nil when absent or paused.
    ///   - state: The player's load state.
    ///   - visibility: Saved score-field switches.
    /// - Returns: The text to show.
    static func line(
        player: SelectedPlayerIdentity, chart: Instrument?, chartAvailable: Bool, score: PlayerScore?,
        state: SelectedPlayerLoadState, visibility: SongMetadataVisibility
    ) -> Line? {
        switch state {
        case .none:
            return Line(text: "Selected player scores are not loaded", gold: true, symbol: nil)
        case .loading:
            return Line(text: "Loading \(player.displayName)'s scores", gold: false, symbol: "hourglass")
        case .syncing:
            return Line(text: "Player scores are syncing", gold: false, symbol: "arrow.triangle.2.circlepath")
        case .failed:
            return Line(text: "Player scores unavailable", gold: true, symbol: "exclamationmark.triangle")
        case .available:
            if chart != nil, !chartAvailable {
                return nil
            } else if let chart, let score, score.score > 0 {
                do {
                    let values = try SongProfileCardPolicy.labels(for: score, chart: chart, visibility: visibility)
                    return Line(text: values.joined(separator: " · "), gold: false, symbol: nil)
                } catch {
                    return Line(text: "Player score metadata unavailable: \(error.localizedDescription)", gold: true, symbol: nil)
                }
            } else if chart != nil {
                return nil
            } else {
                return Line(text: "No visible instrument in Settings", gold: true, symbol: nil)
            }
        }
    }
}
