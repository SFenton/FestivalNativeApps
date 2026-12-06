import Foundation
import FestivalCore
import FestivalDesign

/// Source-order field identity, independent of chart name and native view geometry.
enum SongMetadataKind: String, CaseIterable, Sendable {
    case score
    case accuracy
    case percentile
    case stars
    case season
    case intensity
    case difficulty
    case lastPlayed
    case maxScore
}

/// Web `maxScoreColor`, kept render-independent for the SwiftUI and UIKit pill views.
struct SongMaxScoreTint: Equatable, Sendable {
    let red: Int
    let green: Int
    let blue: Int

    /// Black foreground clears the green end of the lerp at normal and large text sizes.
    var usesDarkText: Bool {
        let rgb = [red, green, blue].map { component -> Double in
            let value = Double(component) / 255
            return value <= 0.04045
                ? value / 12.92
                : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
        return (luminance + 0.05) / 0.05 >= 4.5
    }
}

/// The web's red-to-green max-score colour on a zero-to-100 percent scale.
enum SongMaxScoreColor {
    /// Blend web endpoints `(220,40,40)` to `(34,139,34)`.
    ///
    /// - Parameter percent: Achieved percent, or nil when a maximum is unavailable.
    /// - Returns: Opaque blend, or nil for the neutral unavailable pill.
    static func tint(percent: Double?) -> SongMaxScoreTint? {
        guard let percent, percent.isFinite else { return nil }
        let fraction = min(max(percent / 100, 0), 1)
        return SongMaxScoreTint(
            red: Int((220 * (1 - fraction) + 34 * fraction).rounded()),
            green: Int((40 * (1 - fraction) + 139 * fraction).rounded()),
            blue: Int((40 * (1 - fraction) + 34 * fraction).rounded())
        )
    }
}

/// Source percentile bands, not raw cross-profile rank metadata.
enum SongPercentileTier: Sendable, Equatable {
    case topOne
    case topFive
    case ordinary
}

/// Only validated, independently switchable Songs card content reaches SwiftUI.
enum SongMetadataField: Sendable, Equatable, Identifiable {
    case score(Int)
    case scoreOverMax(score: Int, max: Int?)
    case accuracy(Double?, fullCombo: Bool, percentageVisible: Bool, tint: ScoreAccuracyTint?)
    case percentile(String, tier: SongPercentileTier)
    case stars(count: Int, gold: Bool)
    case season(Int, current: Bool)
    case intensity(Double)
    case difficulty(Int)
    case lastPlayed(String)
    case lastPlayedChart(String, Instrument)
    case maxScore(text: String, percent: Double?)

    var id: SongMetadataKind {
        switch self {
        case .score, .scoreOverMax: .score
        case .accuracy: .accuracy
        case .percentile: .percentile
        case .stars: .stars
        case .season: .season
        case .intensity: .intensity
        case .difficulty: .difficulty
        case .lastPlayed, .lastPlayedChart: .lastPlayed
        case .maxScore: .maxScore
        }
    }

    /// Preserve full spoken meaning while visual pills remain compact.
    ///
    /// - Returns: A chart field's value without depending on fill color or badge shape.
    var announcement: String {
        switch self {
        case let .score(value):
            "Score \(value.formatted())"
        case let .scoreOverMax(score, max):
            max.map { "Score \(score.formatted()) out of \($0.formatted())" }
                ?? "Score \(score.formatted()), maximum unavailable"
        case let .accuracy(value, fullCombo, percentageVisible, tint):
            if !fullCombo && value != nil && tint == nil {
                "Accuracy display unavailable"
            } else if fullCombo {
                if percentageVisible, let value {
                    "Full combo, accuracy \(ScoreFormatting.accuracy(value)) percent"
                } else if percentageVisible {
                    "Full combo, accuracy unavailable"
                } else {
                    "Full combo"
                }
            } else if let value {
                "Accuracy \(ScoreFormatting.accuracy(value)) percent"
            } else {
                "Accuracy unavailable"
            }
        case let .percentile(bucket, _):
            bucket
        case let .stars(count, gold):
            gold ? "\(count) gold stars" : "\(count) stars"
        case let .season(number, current):
            current ? "Current season \(number)" : "Season \(number)"
        case let .intensity(raw):
            "Song intensity \(Int(DifficultyMeter.displayLevel(level: raw, raw: true))) of 7"
        case let .difficulty(number):
            if SongProfileCardPolicy.difficultyNames.indices.contains(number) {
                "\(SongProfileCardPolicy.difficultyNames[number]) difficulty"
            } else {
                "Invalid game difficulty \(number)"
            }
        case let .lastPlayed(value):
            value
        case let .lastPlayedChart(value, chart):
            "\(chart.label), \(value)"
        case let .maxScore(text, _):
            "Max score \(text)"
        }
    }

    /// Retain a plain-text fallback for previously hosted score-state views.
    ///
    /// - Returns: One readable label derived from the same typed field projection.
    var plainLabel: String {
        switch self {
        case let .score(value):
            "Score \(value.formatted())"
        case let .scoreOverMax(score, max):
            "\(score.formatted()) / \(max?.formatted() ?? "—")"
        case let .accuracy(value, fullCombo, percentageVisible, _):
            if percentageVisible, let value {
                "Accuracy \(ScoreFormatting.accuracy(value))%"
            } else if fullCombo {
                "Full combo"
            } else {
                "Accuracy unavailable"
            }
        case let .percentile(bucket, _):
            bucket
        case let .stars(count, gold):
            gold ? "\(count) gold stars" : "\(count) stars"
        case let .season(number, _):
            "Season \(number)"
        case .intensity:
            announcement
        case let .difficulty(number):
            if SongProfileCardPolicy.difficultyNames.indices.contains(number) {
                SongProfileCardPolicy.difficultyNames[number]
            } else {
                "Invalid game difficulty \(number)"
            }
        case let .lastPlayed(value):
            value
        case let .lastPlayedChart(value, _):
            value
        case let .maxScore(text, _):
            text
        }
    }
}

/// Form a source-ordered row without fabricating score, accuracy or profile provenance.
enum SongProfileCardPolicy {
    static let difficultyNames = ["Easy", "Medium", "Hard", "Expert"]

    /// Project one positive, publication-validated score and current catalogue chart.
    ///
    /// - Parameters:
    ///   - score: Current validated compact score, never another selected account's row.
    ///   - chart: First enabled or explicitly filtered solo chart.
    ///   - song: Typed catalogue song for chart Intensity; nil only in legacy hosted fallbacks.
    ///   - currentSeason: Optional, independently validated catalogue season.
    ///   - visibility: Saved switches; an independent FC cue survives hiding Percentage.
    /// - Returns: Source-default field order, with unsupported values omitted explicitly.
    /// - Throws: Invalid reported accuracy tint, never replaced with a plausible pill.
    static func fields(
        for score: PlayerScore, chart: Instrument,
        song: Song?, currentSeason: Int?,
        visibility: SongMetadataVisibility,
        sortMode: SongSortMode = .title,
        latestPlayed: (Instrument, String)? = nil
    ) throws -> [SongMetadataField] {
        try projectedFields(
            score: score.score, accuracy: score.accuracy, fullCombo: score.isFullCombo == true,
            rank: score.rank, totalEntries: score.totalEntries, stars: score.stars,
            season: score.season, intensity: song?.difficulty?.chartedValue(for: chart),
            difficulty: score.difficulty,
            lastPlayed: score.validLastPlayedAt ?? score.lastPlayedAt,
            maxScore: song?.maxScore(for: chart),
            currentSeason: currentSeason, visibility: visibility,
            sortMode: sortMode, latestPlayed: latestPlayed
        )
    }

    /// Project one band's published song score (`/song-rows`) like a player's: the web
    /// maps it to a score row (`bandPerformanceToPlayerScore`) and shows score,
    /// accuracy/FC, percentile, stars, season and last played; bands have no chart, so
    /// no Intensity or game difficulty.
    ///
    /// - Parameters:
    ///   - entry: The selected band's validated, publication-matched row for this song.
    ///   - currentSeason: Optional, independently validated catalogue season.
    ///   - visibility: Saved switches; an independent FC cue survives hiding Percentage.
    /// - Returns: Source-default field order; empty for a zero score.
    /// - Throws: Invalid reported accuracy tint, never replaced with a plausible pill.
    static func bandFields(
        for entry: BandSongPerformanceEntry, currentSeason: Int?,
        visibility: SongMetadataVisibility,
        sortMode: SongSortMode = .title
    ) throws -> [SongMetadataField] {
        try projectedFields(
            score: entry.score, accuracy: entry.accuracy.map(Double.init),
            fullCombo: entry.isFullCombo == true,
            rank: entry.rank, totalEntries: entry.totalEntries, stars: entry.stars,
            season: entry.season, intensity: nil, difficulty: nil, lastPlayed: entry.endTime,
            maxScore: nil, currentSeason: currentSeason, visibility: visibility,
            sortMode: sortMode, latestPlayed: nil
        )
    }

    /// The shared field projection behind player and band rows.
    ///
    /// - Parameters:
    ///   - score: Positive score; zero or less yields no fields.
    ///   - accuracy: Expanded accuracy (ten-thousandths of a percent).
    ///   - fullCombo: The service reported a full combo.
    ///   - rank: Leaderboard rank for the percentile bucket.
    ///   - totalEntries: Leaderboard size for the percentile bucket.
    ///   - stars: Raw stars, 6 meaning gold.
    ///   - season: Season the score was set in.
    ///   - intensity: Catalogue chart Intensity, nil for bands.
    ///   - difficulty: Game difficulty index, nil for bands.
    ///   - lastPlayed: ISO 8601 date the score was set.
    ///   - currentSeason: Current catalogue season.
    ///   - visibility: Saved switches.
    /// - Returns: Fields in source order.
    /// - Throws: Invalid reported accuracy tint.
    private static func projectedFields(
        score: Int, accuracy rawAccuracy: Double?, fullCombo combo: Bool,
        rank: Int?, totalEntries: Int?, stars: Int?, season: Int?,
        intensity: Double?, difficulty: Double?, lastPlayed: String?,
        maxScore: Int?, currentSeason: Int?, visibility: SongMetadataVisibility,
        sortMode: SongSortMode, latestPlayed: (Instrument, String)?
    ) throws -> [SongMetadataField] {
        guard score > 0 else { return [] }
        var fields: [SongMetadataField] = []
        if sortMode.isMaxScoreMode {
            fields.append(.scoreOverMax(score: score, max: maxScore))
        } else if visibility.score {
            fields.append(.score(score))
        }
        if visibility.percentage || combo {
            let accuracy = visibility.percentage ? rawAccuracy : nil
            if let accuracy {
                let tint = combo ? nil : try ScoreFormatting.accuracyTint(accuracy)
                fields.append(
                    .accuracy(accuracy, fullCombo: combo,
                              percentageVisible: visibility.percentage, tint: tint)
                )
            } else if combo {
                fields.append(
                    .accuracy(nil, fullCombo: true,
                              percentageVisible: visibility.percentage, tint: nil)
                )
            }
        }
        if visibility.percentile, let rank, let total = totalEntries,
           let bucket = ScoreFormatting.percentileBucket(rank: rank, totalEntries: total) {
            let percentile = min(Double(rank) / Double(total) * 100, 100)
            let tier: SongPercentileTier = percentile <= 1
                ? .topOne : percentile <= 5 ? .topFive : .ordinary
            fields.append(.percentile(bucket, tier: tier))
        }
        if visibility.stars, let stars, stars > 0 {
            fields.append(.stars(count: stars >= 6 ? 5 : stars, gold: stars >= 6))
        }
        if visibility.season, let season, season > 0 {
            fields.append(.season(season, current: currentSeason == season))
        }
        if visibility.intensity, let intensity {
            fields.append(.intensity(intensity))
        }
        if visibility.difficulty, let difficulty,
           difficulty.rounded() == difficulty, (0...3).contains(difficulty) {
            fields.append(.difficulty(Int(difficulty)))
        }
        if sortMode == .lastPlayed {
            if let latestPlayed {
                fields.append(.lastPlayedChart(
                    lastPlayedText(latestPlayed.1), latestPlayed.0
                ))
            } else if let lastPlayed {
                fields.append(.lastPlayed(lastPlayedText(lastPlayed)))
            }
        }
        if sortMode.isMaxScoreMode {
            let percent = maxScore.map { Double(score) / Double($0) * 100 }
            let text: String
            if let maxScore {
                if sortMode == .maxDistance {
                    let value = Double(score) / Double(maxScore) * 100
                    text = "\(value.formatted(.number.precision(.fractionLength(1))))%"
                } else {
                    let difference = score - maxScore
                    text = difference.formatted(.number.sign(strategy: .always()))
                }
            } else {
                text = "—"
            }
            fields.append(.maxScore(text: text, percent: percent))
        }
        return fields
    }

    /// Format a Last Played value exactly like the web row's date-only pill.
    ///
    /// - Parameter raw: Effective ISO timestamp.
    /// - Returns: Abbreviated local date, or the raw value when it is malformed.
    static func lastPlayedText(_ raw: String) -> String {
        guard let date = try? Date.ISO8601FormatStyle().parse(raw) else { return raw }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    /// Derive the existing fallback label from the same typed source-ordered fields.
    ///
    /// - Parameters:
    ///   - score: Validated player score in the current chart.
    ///   - chart: Visible chart used for the fallback's context label.
    ///   - visibility: Saved independent score switches.
    /// - Returns: Chart context followed by enabled readable values.
    /// - Throws: The typed projection's explicit invalid-accuracy error.
    static func labels(
        for score: PlayerScore, chart: Instrument,
        visibility: SongMetadataVisibility,
        sortMode: SongSortMode = .title
    ) throws -> [String] {
        [chart.label] + (try fields(
            for: score, chart: chart, song: nil,
            currentSeason: nil, visibility: visibility, sortMode: sortMode
        )).map(\.plainLabel)
    }

    /// Apply the Song row field order (`MetadataField.songRowOrder`: the
    /// `SettingsReorderList` order while Independent Visual Order is on, else the web
    /// default) to an already visibility-filtered field list. The first field after reordering becomes the row's right-aligned
    /// primary pill; the rest become `SongProfileMetadataPills`.
    ///
    /// - Parameters:
    ///   - fields: Source-ordered fields `fields(for:chart:song:currentSeason:visibility:)` returned.
    ///   - order: Every field once, from `MetadataField.songRowOrder(independent:saved:)`.
    /// - Returns: The same fields in the saved order (stable sort: a field kind
    ///   Settings doesn't mention, which cannot happen for a currently-defined
    ///   case, keeps its source position at the end).
    static func reordered(_ fields: [SongMetadataField], by order: [MetadataField]) -> [SongMetadataField] {
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { index, field in
            (field.songMetadataKind, index)
        })
        return fields.sorted { (rank[$0.id] ?? Int.max) < (rank[$1.id] ?? Int.max) }
    }

}

/// Web `SongRow` field priority for the effective sort.
enum SongRowFieldOrder {
    /// Promote the active sort's metadata, or score/max pair for max-score sorts.
    ///
    /// - Parameters:
    ///   - fields: Renderable row fields.
    ///   - settingsOrder: Saved Settings field order.
    ///   - sortMode: Effective, non-paused mode.
    /// - Returns: Stable row order with the active key first.
    static func order(
        _ fields: [SongMetadataField],
        settingsOrder: [MetadataField],
        sortMode: SongSortMode
    ) -> [SongMetadataField] {
        let settings = SongProfileCardPolicy.reordered(fields, by: settingsOrder)
        if sortMode.isMaxScoreMode {
            let leading: [SongMetadataKind] = [.score, .maxScore]
            return leading.flatMap { kind in settings.filter { $0.id == kind } }
                + settings.filter { !leading.contains($0.id) }
        }
        guard let kind = sortMode.rowMetadataKind else { return settings }
        return settings.filter { $0.id == kind } + settings.filter { $0.id != kind }
    }
}

extension SongSortMode {
    /// The field a score-aware sort promotes in a Songs row.
    fileprivate var rowMetadataKind: SongMetadataKind? {
        switch self {
        case .score: .score
        case .percentage: .accuracy
        case .percentile: .percentile
        case .stars: .stars
        case .season: .season
        case .intensity: .intensity
        case .difficulty: .difficulty
        case .lastPlayed: .lastPlayed
        default: nil
        }
    }
}

extension MetadataField {
    /// Map Settings' persisted field identity to the Songs card's own field kind.
    var songMetadataKind: SongMetadataKind {
        switch self {
        case .score: .score
        case .percentage: .accuracy
        case .percentile: .percentile
        case .season: .season
        case .intensity: .intensity
        case .difficulty: .difficulty
        case .stars: .stars
        case .lastPlayed: .lastPlayed
        }
    }
}
