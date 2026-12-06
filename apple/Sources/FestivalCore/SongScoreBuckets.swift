import Foundation

// MARK: - Stars and percentile buckets

/// The web Songs filter's star buckets (`FilterModal.tsx` `StarsToggles`): 6 is gold
/// (five gold stars), 5…1 are white stars and 0 is "No Score".
public enum SongStarsBucket {
    /// Every bucket key, in the web's display order (gold first, No Score last).
    public static let keys: [Int] = [6, 5, 4, 3, 2, 1, 0]

    /// The bucket a selected-player score falls in (web `score?.stars ?? 0`).
    ///
    /// - Parameter score: The selected player's score on the Songs instrument, or nil.
    /// - Returns: The raw star count, 0 without a score.
    public static func key(for score: PlayerScore?) -> Int {
        score?.stars ?? 0
    }

    /// Spoken and visible filter label for a bucket.
    ///
    /// - Parameter key: One of ``keys``.
    /// - Returns: "No Score", "5 gold stars", "1 star", …
    public static func label(_ key: Int) -> String {
        switch key {
        case 0: "No Score"
        case 6: "5 gold stars"
        case 1: "1 star"
        default: "\(key) stars"
        }
    }
}

/// The web Songs filter's percentile buckets (`FilterModal.tsx` `PercentileToggles`,
/// `useFilteredSongs.ts`): Top 1%…Top 100%, and 0 for "No Score" (no score, or no
/// published rank).
public enum SongPercentileBucket {
    /// Thresholds, best first (`PERCENTILE_THRESHOLDS`).
    public static let thresholds: [Int] = [1, 2, 3, 4, 5, 10, 15, 20, 25, 30, 40, 50, 60, 70, 80, 90, 100]
    /// Every bucket key in the web's display order ("No Score" first).
    public static let keys: [Int] = [0] + thresholds

    /// The bucket a selected-player score falls in: the first threshold at or above
    /// `rank / totalEntries × 100` (capped at 100), or 0 without a positive rank and field.
    ///
    /// - Parameter score: The selected player's score on the Songs instrument, or nil.
    /// - Returns: A threshold from ``thresholds``, or 0.
    public static func key(for score: PlayerScore?) -> Int {
        guard let fraction = rankFraction(score) else { return 0 }
        let percentile = min(fraction * 100, 100)
        return thresholds.first { percentile <= Double($0) } ?? 100
    }

    /// `rank / totalEntries` for a ranked score (web `compareByMode('percentile')`).
    ///
    /// - Parameter score: A selected-player score, or nil.
    /// - Returns: The fraction, or nil without a positive rank and field size.
    static func rankFraction(_ score: PlayerScore?) -> Double? {
        guard let rank = score?.rank, let total = score?.totalEntries, rank > 0, total > 0 else {
            return nil
        }
        return Double(rank) / Double(total)
    }

    /// Visible filter label for a bucket.
    ///
    /// - Parameter key: One of ``keys``.
    /// - Returns: "No Score" or "Top 5%".
    public static func label(_ key: Int) -> String {
        key == 0 ? "No Score" : "Top \(key)%"
    }
}

/// The web Songs filter's season buckets (`SeasonToggles`): the seasons the selected
/// player has scores in, plus 0 for "No Score".
public enum SongSeasonBucket {
    /// Largest season key accepted from saved preferences.
    public static let maximumSeason = 999

    /// The bucket a selected-player score falls in (web `score?.season ?? 0`).
    ///
    /// - Parameter score: The selected player's score on the Songs instrument, or nil.
    /// - Returns: The season, 0 without a score or season.
    public static func key(for score: PlayerScore?) -> Int {
        score?.season ?? 0
    }

    /// Keys to offer: the seasons present in the player's scores, ascending, then 0.
    ///
    /// - Parameter scores: The selected player's score index.
    /// - Returns: Distinct positive seasons followed by 0 (web `[...availableSeasons, 0]`).
    public static func keys(in scores: [String: [Instrument: PlayerScore]]) -> [Int] {
        let seasons = Set(scores.values.flatMap { $0.values.compactMap(\.season) }.filter { $0 > 0 })
        return seasons.sorted() + [0]
    }

    /// Visible filter label.
    ///
    /// - Parameter key: A season or 0.
    /// - Returns: "No Score" or "Season 5".
    public static func label(_ key: Int) -> String {
        key == 0 ? "No Score" : "Season \(key)"
    }
}

/// The web Songs filter's intensity buckets (`DifficultyToggles`): the chart's 0–6
/// intensity shown as 1–7 bars, and 0 for an uncharted instrument.
public enum SongIntensityBucket {
    /// Every key in the web's display order.
    public static let keys: [Int] = [1, 2, 3, 4, 5, 6, 7, 0]

    /// The bucket for a song on one chart (web `trunc(diff) + 1`, clamped to 1…7).
    ///
    /// - Parameters:
    ///   - song: Catalogue song.
    ///   - instrument: The Songs instrument.
    /// - Returns: 1…7, or 0 when the chart has no intensity.
    public static func key(for song: Song, instrument: Instrument) -> Int {
        guard let value = song.difficulty?.chartedValue(for: instrument) else { return 0 }
        return min(7, max(1, Int(value.rounded(.towardZero)) + 1))
    }

    /// Visible filter label.
    ///
    /// - Parameter key: One of ``keys``.
    /// - Returns: "No Score" or "Intensity 3 of 7".
    public static func label(_ key: Int) -> String {
        key == 0 ? "No Score" : "Intensity \(key) of 7"
    }
}

/// The four web bucket filters that read one Songs instrument.
public enum SongBucketKind: String, CaseIterable, Sendable, Identifiable {
    case season
    case percentile
    case stars
    case intensity

    public var id: String { rawValue }

    /// Whether a key can be saved for this filter.
    ///
    /// - Parameter key: Candidate bucket key.
    /// - Returns: True for a known star/percentile/intensity key or a season 0…999.
    public func accepts(_ key: Int) -> Bool {
        switch self {
        case .season: (0...SongSeasonBucket.maximumSeason).contains(key)
        case .percentile: SongPercentileBucket.keys.contains(key)
        case .stars: SongStarsBucket.keys.contains(key)
        case .intensity: SongIntensityBucket.keys.contains(key)
        }
    }

    /// Whether the check reads the selected player's scores (intensity reads the song).
    public var needsScores: Bool { self != .intensity }
}

// MARK: - Player-mode sorting

/// The web's `compareByMode` for selected-player sorts.
enum SongScoreSortKey {
    /// Compare two songs' selected-player scores; a song without a score sorts after
    /// one with a score in ascending order (and, reversed, before it in descending
    /// order, like the web's `cmp * dir`).
    ///
    /// - Parameters:
    ///   - left: First song's score on the Songs instrument.
    ///   - right: Second song's score.
    ///   - mode: Score, Percentile or Stars.
    /// - Returns: The primary order; ties fall back to title in the caller.
    static func compare(_ left: PlayerScore?, _ right: PlayerScore?, mode: SongSortMode) -> ComparisonResult {
        switch (left, right) {
        case (nil, nil): return .orderedSame
        case (nil, _): return .orderedDescending
        case (_, nil): return .orderedAscending
        case let (left?, right?):
            switch mode {
            case .score:
                return compare(Double(left.score), Double(right.score))
            case .percentage:
                let accuracy = compare(left.accuracy ?? 0, right.accuracy ?? 0)
                guard accuracy == .orderedSame else { return accuracy }
                return compare(left.isFullCombo == true ? 1 : 0, right.isFullCombo == true ? 1 : 0)
            case .stars:
                return compare(Double(left.stars ?? 0), Double(right.stars ?? 0))
            case .percentile:
                // Unranked is +∞ on the web; two unranked scores tie.
                let lhs = SongPercentileBucket.rankFraction(left) ?? .infinity
                let rhs = SongPercentileBucket.rankFraction(right) ?? .infinity
                return compare(lhs, rhs)
            case .season:
                return compare(Double(left.season ?? 0), Double(right.season ?? 0))
            case .difficulty:
                return compare(left.difficulty ?? -1, right.difficulty ?? -1)
            case .hasFC:
                return compare(left.isFullCombo == true ? 1 : 0, right.isFullCombo == true ? 1 : 0)
            case .lastPlayed:
                let lhs = left.validLastPlayedAt ?? left.lastPlayedAt ?? ""
                let rhs = right.validLastPlayedAt ?? right.lastPlayedAt ?? ""
                if !lhs.isEmpty, rhs.isEmpty { return .orderedAscending }
                if lhs.isEmpty, !rhs.isEmpty { return .orderedDescending }
                return lhs.localizedCompare(rhs)
            default:
                return .orderedSame
            }
        }
    }

    private static func compare(_ left: Double, _ right: Double) -> ComparisonResult {
        if left == right { return .orderedSame }
        return left < right ? .orderedAscending : .orderedDescending
    }
}

// MARK: - Player-mode sections

/// A nonempty run of rows sorted by a score-aware mode, grouped like the web's quick links.
public struct SongScoreSection: Identifiable, Sendable {
    /// Bucket key: "no-score", "no-rank", a score floor, a percentile or a star count.
    public let key: String
    /// Header and quick-link title (web labels: "1.2M+", "5%", "5★", "No Score").
    public let label: String
    /// VoiceOver label ("5 stars" rather than "5 black star").
    public let spokenLabel: String
    public internal(set) var songs: [Song]

    public var id: String { key }

    /// The web's quick-link bucket for one sorted song.
    ///
    /// - Parameters:
    ///   - song: Catalogue row providing chart intensity and max score.
    ///   - score: Selected-player score on the sort chart.
    ///   - latestPlayed: Most-recent visible chart play for Last Played.
    ///   - chart: Explicit sort chart, if any.
    ///   - mode: Score-aware or catalogue-backed instrument sort.
    ///   - now: Clock injected for deterministic Last Played buckets.
    /// - Returns: Key, visible label and spoken label.
    static func bucket(
        for song: Song, score: PlayerScore?, latestPlayed: (Instrument, String)?,
        chart: Instrument?, mode: SongSortMode, now: Date
    ) -> (key: String, label: String, spoken: String) {
        switch mode {
        case .hasFC:
            guard let score, score.score > 0 else {
                return ("no-score", "No Score", "No Score")
            }
            return score.isFullCombo == true
                ? ("fc", "FC", "Full combo")
                : ("no-fc", "No FC", "No full combo")
        case .lastPlayed:
            let played = chart == nil
                ? latestPlayed?.1
                : score?.validLastPlayedAt ?? score?.lastPlayedAt
            return lastPlayedBucket(played, now: now)
        case .score:
            guard let value = score?.score, value > 0 else { return ("no-score", "No Score", "No Score") }
            let step = value >= 1_000_000 ? 100_000 : 50_000
            let floor = (value / step) * step
            let text = "\(compactNumber(floor))+"
            return (String(floor), text, "\(floor.formatted()) or more")
        case .percentage:
            guard let accuracy = score?.accuracy, accuracy.isFinite, accuracy > 0 else {
                return ("no-score", "No Score", "No Score")
            }
            let percent = accuracy / 10_000
            switch percent {
            case 100...: return ("100", "100%", "100 percent")
            case 99...: return ("99", "99%", "99 percent")
            case 98...: return ("98", "98%", "98 percent")
            case 95...: return ("95", "95-97%", "95 to 97 percent")
            case 90...: return ("90", "90-94%", "90 to 94 percent")
            default: return ("lt90", "<90%", "Under 90 percent")
            }
        case .percentile:
            let key = SongPercentileBucket.key(for: score)
            guard key > 0 else { return ("no-rank", "No Rank", "No Rank") }
            return (String(key), "\(key)%", "Top \(key)%")
        case .stars:
            guard let stars = score?.stars, stars > 0 else { return ("no-score", "No Score", "No Score") }
            let spoken = stars >= 6 ? "Gold stars" : (stars == 1 ? "1 star" : "\(stars) stars")
            return (String(stars), "\(stars)★", spoken)
        case .season:
            guard let season = score?.season, season > 0 else {
                return ("no-season", "No Season", "No Season")
            }
            return ("s\(season)", "S\(season)", "Season \(season)")
        case .intensity:
            guard let chart, let raw = song.difficulty?.chartedValue(for: chart) else {
                return ("unknown", "Unknown Intensity", "Unknown Intensity")
            }
            let bars = min(7, max(1, Int(raw) + 1))
            return (String(Int(raw)), "\(bars)", "Intensity \(bars) of 7")
        case .difficulty:
            guard let score, score.score > 0 else {
                return ("no-score", "No Score", "No Score")
            }
            guard let difficulty = score.difficulty, difficulty.isFinite, difficulty >= 0 else {
                return ("unknown", "Unknown Difficulty", "Unknown Difficulty")
            }
            let names = ["Easy", "Medium", "Hard", "Expert"]
            let label = difficulty.rounded() == difficulty && names.indices.contains(Int(difficulty))
                ? names[Int(difficulty)] : difficulty.formatted()
            return (String(difficulty), label, label)
        case .maxDistance:
            return maxDistanceBucket(score, max: chart.flatMap(song.maxScore))
        case .maxScoreDiff:
            return maxScoreDiffBucket(score, max: chart.flatMap(song.maxScore))
        default:
            return ("none", "", "")
        }
    }

    private static func lastPlayedBucket(
        _ raw: String?, now: Date
    ) -> (key: String, label: String, spoken: String) {
        guard let raw else { return ("never", "Never Played", "Never Played") }
        guard let date = try? Date.ISO8601FormatStyle().parse(raw) else {
            return ("older", "Older", "Older")
        }
        let days = max(0, now.timeIntervalSince(date) / 86_400)
        switch days {
        case ..<1: return ("today", "Today", "Today")
        case ..<7: return ("week", "This Week", "This Week")
        case ..<31: return ("month", "This Month", "This Month")
        case ..<366: return ("year", "This Year", "This Year")
        default: return ("older", "Older", "Older")
        }
    }

    private static func maxDistanceBucket(
        _ score: PlayerScore?, max: Int?
    ) -> (key: String, label: String, spoken: String) {
        guard let score = score?.score, score > 0 else {
            return ("no-score", "No Score", "No Score")
        }
        guard let max, max > 0 else {
            return ("max-unavailable", "Max Score Unavailable", "Max Score Unavailable")
        }
        let ratio = Double(score) / Double(max)
        switch ratio {
        case 1...: return ("100", "100%", "100 percent")
        case 0.99...: return ("99", "99%+", "99 percent or more")
        case 0.98...: return ("98", "98%+", "98 percent or more")
        case 0.95...: return ("95", "95%+", "95 percent or more")
        case 0.90...: return ("90", "90%+", "90 percent or more")
        default: return ("lt90", "<90%", "Under 90 percent")
        }
    }

    private static func maxScoreDiffBucket(
        _ score: PlayerScore?, max: Int?
    ) -> (key: String, label: String, spoken: String) {
        guard let score = score?.score, score > 0 else {
            return ("no-score", "No Score", "No Score")
        }
        guard let max, max > 0 else {
            return ("max-unavailable", "Max Score Unavailable", "Max Score Unavailable")
        }
        let difference = score - max
        if difference >= 0 { return ("max", "At Max", "At Max") }
        if difference >= -1_000 { return ("lt1k", "<1k", "Within 1,000") }
        if difference >= -5_000 { return ("lt5k", "<5k", "Within 5,000") }
        if difference >= -10_000 { return ("lt10k", "<10k", "Within 10,000") }
        if difference >= -25_000 { return ("lt25k", "<25k", "Within 25,000") }
        if difference >= -50_000 { return ("lt50k", "<50k", "Within 50,000") }
        return ("gte50k", "50k+", "50,000 or more below max")
    }

    /// The web's `formatCompactNumber`: 1.2M, 950k.
    ///
    /// - Parameter value: A non-negative score floor.
    /// - Returns: Compact text.
    static func compactNumber(_ value: Int) -> String {
        if value >= 1_000_000 {
            let millions = Double(value) / 1_000_000
            return millions == millions.rounded()
                ? "\(Int(millions))M" : String(format: "%.1fM", millions)
        }
        if value >= 1_000 {
            return "\(Int((Double(value) / 1_000).rounded()))k"
        }
        return "\(value)"
    }
}
