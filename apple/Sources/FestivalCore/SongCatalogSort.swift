import Foundation

/// Which Songs sort section owns a mode.
public enum SongSortGroup: Sendable {
    /// Catalogue and public Shop modes, offered to everyone.
    case catalogue
    /// Selected-player modes across visible charts.
    case player
    /// Modes that require one explicit chart filter.
    case singleChart
}

/// Songs sort modes, preserving the web's persisted raw identifiers.
public enum SongSortMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case title
    case artist
    case year
    case duration
    case shop
    case hasFC = "hasfc"
    case lastPlayed = "lastplayed"
    case score
    case percentage
    case percentile
    case stars
    case season = "seasonachieved"
    case intensity
    case difficulty
    case maxDistance = "maxdistance"
    case maxScoreDiff = "maxscorediff"

    public var id: String { rawValue }

    /// Modes offered in the catalogue section, independent of a selected profile.
    public static let catalogueModes: [SongSortMode] = [.title, .artist, .year, .duration, .shop]

    /// Selected-player modes offered before the filtered-instrument section.
    public static let playerModes: [SongSortMode] = [.hasFC, .lastPlayed]

    /// Modes offered for one filtered instrument, in the web's order.
    public static let singleChartModes: [SongSortMode] = [
        .score, .percentage, .percentile, .stars, .season, .intensity, .difficulty,
        .maxDistance, .maxScoreDiff,
    ]

    /// Temporary compatibility alias for consumers moved in the next implementation commit.
    @available(*, deprecated, renamed: "singleChartModes")
    public static let playerChartModes: [SongSortMode] = [.score, .percentile, .stars]

    /// The sheet section where the mode belongs.
    public var group: SongSortGroup {
        switch self {
        case .title, .artist, .year, .duration, .shop: .catalogue
        case .hasFC, .lastPlayed: .player
        default: .singleChart
        }
    }

    /// Whether the comparator reads a selected-player score index.
    public var needsScores: Bool { group != .catalogue && self != .intensity }

    /// Whether the comparator needs one explicit chart filter.
    public var needsChart: Bool { group == .singleChart }

    /// Whether the comparator uses a score and catalogue maximum pair.
    public var isMaxScoreMode: Bool { self == .maxDistance || self == .maxScoreDiff }

    /// Settings metadata key governing availability and row promotion.
    public var metadataKey: String? {
        switch self {
        case .score: "score"
        case .percentage: "percentage"
        case .percentile: "percentile"
        case .stars: "stars"
        case .season: "seasonachieved"
        case .intensity: "intensity"
        case .difficulty: "difficulty"
        case .lastPlayed: "lastplayed"
        default: nil
        }
    }

    /// Temporary compatibility predicate for consumers moved in the next implementation commit.
    @available(*, deprecated, renamed: "needsChart")
    public var isPlayerChartMode: Bool { needsChart }

    /// Name the available sort without implying profile-only data exists.
    ///
    /// - Returns: User-facing native sort choice.
    public var label: String {
        switch self {
        case .title: "Title"
        case .artist: "Artist"
        case .year: "Year"
        case .duration: "Duration"
        case .shop: "Item Shop"
        case .hasFC: "Has FC"
        case .lastPlayed: "Last Played"
        case .score: "Score"
        case .percentage: "Percentage"
        case .percentile: "Percentile"
        case .stars: "Stars"
        case .season: "Season"
        case .intensity: "Intensity"
        case .difficulty: "Difficulty"
        case .maxDistance: "Max Score %"
        case .maxScoreDiff: "Max Score Diff"
        }
    }

    /// Spoken sheet label where the visual percent glyph is ambiguous.
    public var accessibilityLabel: String {
        self == .maxDistance ? "Max Score percent" : label
    }
}

/// Source Shop quick-link buckets, ordered by their first song in the sorted list.
public enum SongShopSectionKind: String, Identifiable, Sendable {
    case leavingTomorrow = "leaving-tomorrow"
    case inShop = "in-shop"
    case notInShop = "not-in-shop"

    public var id: String { rawValue }
}

/// A nonempty Shop bucket whose songs preserve their relative sorted order.
public struct SongShopSection: Identifiable, Sendable {
    public let kind: SongShopSectionKind
    public internal(set) var songs: [Song]

    public var id: SongShopSectionKind { kind }
}

/// Duration quick-link buckets, ported from web `songQuickLinks.ts:193-202`.
public enum SongDurationBucket: String, Identifiable, CaseIterable, Sendable {
    case unknown
    case under1
    case oneToTwo = "1to2"
    case twoToThree = "2to3"
    case threeToFour = "3to4"
    case fourToFive = "4to5"
    case fiveToSix = "5to6"
    case sixToSeven = "6to7"
    case sevenToEight = "7to8"
    case eightToNine = "8to9"
    case nineToTen = "9to10"
    case over10

    public var id: String { rawValue }

    /// Section header and quick-link title. Operator decision (2026-09-28): one-minute
    /// buckets from "Under 1 Minute" to "Over 10 Minutes", instead of the web's
    /// `<2m`…`5m+` (`.agents/pages/songs/spec.md`, operator decisions).
    public var label: String {
        switch self {
        case .unknown: "Unknown Duration"
        case .under1: "Under 1 Minute"
        case .over10: "Over 10 Minutes"
        default:
            "\(lowerMinute)–\(lowerMinute + 1) Minutes"
        }
    }

    /// Whole minutes at the bucket's lower bound (1 for `1to2`); 0 for the edge buckets.
    private var lowerMinute: Int {
        Self.allCases.firstIndex(of: self).map { max(0, $0 - 1) } ?? 0
    }

    /// Classify a catalogue duration into its bucket.
    ///
    /// - Parameter seconds: `Song.durationSeconds`, or nil.
    /// - Returns: `.unknown` for a missing or nonpositive duration; `.over10` from 600 s.
    public init(seconds: Int?) {
        guard let seconds, seconds > 0 else {
            self = .unknown
            return
        }
        let minutes = seconds / 60
        if minutes >= 10 {
            self = .over10
        } else {
            // allCases: unknown, under1, 1to2 … 9to10 → index minutes + 1.
            self = Self.allCases[minutes + 1]
        }
    }
}

/// A Year section: a decade ("1970s") or "Unknown Year" (web `songQuickLinks.ts:184-190`).
public struct SongYearSection: Identifiable, Sendable {
    /// Decade start (1970), or nil for a missing year.
    public let decade: Int?
    public internal(set) var songs: [Song]

    /// Stable id ("1970" or "unknown"), also the quick-link id suffix.
    public var id: String { decade.map(String.init) ?? "unknown" }

    /// Header and quick-link title.
    public var label: String { decade.map { "\($0)s" } ?? "Unknown Year" }
}

/// A nonempty Duration bucket whose songs preserve their relative sorted order.
public struct SongDurationSection: Identifiable, Sendable {
    public let bucket: SongDurationBucket
    public internal(set) var songs: [Song]

    public var id: SongDurationBucket { bucket }
}

/// One available, publication-matched score index as seen by Songs sorting.
public struct SongSortScores: Sendable {
    /// The filtered chart, or the first Settings-visible chart for Has FC.
    public let chart: Instrument?
    /// Settings-visible charts in service order for unfiltered Last Played.
    public let visible: [Instrument]
    /// Effective scores after the selected Invalid Score policy.
    public let index: [String: [Instrument: PlayerScore]]

    /// Create score-aware sort inputs without changing their provenance.
    ///
    /// - Parameters:
    ///   - chart: Filtered chart, or first visible chart.
    ///   - visible: Settings-visible charts in service order.
    ///   - index: Effective score index for the same catalogue publication.
    public init(
        chart: Instrument?, visible: [Instrument],
        index: [String: [Instrument: PlayerScore]]
    ) {
        self.chart = chart
        self.visible = visible
        self.index = index
    }

    /// Return one song's effective score on a chart.
    ///
    /// - Parameters:
    ///   - songId: Catalogue song.
    ///   - chart: Solo chart.
    /// - Returns: The effective score when present.
    public func score(_ songId: String, _ chart: Instrument) -> PlayerScore? {
        index[songId]?[chart]
    }

    /// Return the score on the sort's single/default chart.
    ///
    /// - Parameter songId: Catalogue song.
    /// - Returns: The effective score when a chart is available and scored.
    public func chartScore(_ songId: String) -> PlayerScore? {
        chart.flatMap { score(songId, $0) }
    }

    /// Find the newest play across Settings-visible charts.
    ///
    /// - Parameter songId: Catalogue song.
    /// - Returns: The winning chart and its ISO timestamp, or nil.
    public func latestPlayed(_ songId: String) -> (Instrument, String)? {
        visible.compactMap { chart -> (Instrument, String)? in
            let score = score(songId, chart)
            guard let played = score?.validLastPlayedAt ?? score?.lastPlayedAt else { return nil }
            return (chart, played)
        }.max { $0.1 < $1.1 }
    }
}

/// Sort typed catalogue fields, validated public Shop membership and effective player scores.
public enum SongCatalogSort {
    /// Order catalogue rows with source ties and a stable ID for otherwise equal songs.
    ///
    /// - Parameters:
    ///   - songs: Typed songs after search and instrument filtering.
    ///   - mode: Public catalogue or Item Shop sorting field selected by the user.
    ///   - ascending: Reverse all fields and title ties when false.
    ///   - shopSongIds: Validated public Shop membership, required for `.shop` even when empty.
    ///   - scores: Effective selected-player scores from the catalogue's publication.
    ///   - chart: Explicit chart for Intensity when no player score index is required.
    /// - Returns: New array in the requested order, leaving its input unchanged.
    /// - Throws: `FestivalAPIError.invalidShop` if Shop sorting has no validated feed;
    ///   `FestivalAPIError.invalidPlayerProfile` if a player mode has no score index.
    public static func sorted(
        _ songs: [Song], mode: SongSortMode, ascending: Bool,
        shopSongIds: Set<String>? = nil,
        scores: SongSortScores? = nil,
        chart: Instrument? = nil
    ) throws -> [Song] {
        guard mode != .shop || shopSongIds != nil else {
            throw FestivalAPIError.invalidShop
        }
        guard !mode.needsScores || scores != nil else {
            throw FestivalAPIError.invalidPlayerProfile
        }
        let filteredChart = chart
        let resolvedChart = chart ?? scores?.chart
        guard !mode.needsChart || resolvedChart != nil else {
            throw FestivalAPIError.invalidPlayerProfile
        }
        guard mode != .hasFC || resolvedChart != nil else {
            throw FestivalAPIError.invalidPlayerProfile
        }
        let membership = shopSongIds ?? []
        let prepared = songs.map { song in
            PreparedSong(
                song: song,
                score: resolvedChart.flatMap { scores?.score(song.songId, $0) },
                latestPlayed: scores?.latestPlayed(song.songId)
            )
        }
        return prepared.sorted { left, right in
            let primary = primary(
                left, right, mode: mode, ascending: ascending,
                membership: membership, chart: resolvedChart,
                filteredChart: filteredChart
            )
            let title = left.song.title.localizedCompare(right.song.title)
            let result: ComparisonResult
            if primary != .orderedSame {
                result = primary
            } else if title != .orderedSame || mode != .shop {
                result = title
            } else {
                let artist = left.song.artist.localizedCompare(right.song.artist)
                result = artist == .orderedSame
                    ? compare(left.song.year ?? 0, right.song.year ?? 0) : artist
            }
            if result == .orderedSame {
                return ascending
                    ? left.song.songId < right.song.songId
                    : left.song.songId > right.song.songId
            }
            return ascending ? result == .orderedAscending : result == .orderedDescending
        }.map { $0.song }
    }

    /// Temporary compatibility for the current Apple UI until it passes full sort inputs.
    @available(*, deprecated, message: "Pass a SongSortScores value")
    public static func sorted(
        _ songs: [Song], mode: SongSortMode, ascending: Bool,
        shopSongIds: Set<String>? = nil,
        chartScores: [String: PlayerScore]?
    ) throws -> [Song] {
        let scores = chartScores.map {
            SongSortScores(
                chart: .lead, visible: [.lead],
                index: $0.mapValues { [.lead: $0] }
            )
        }
        return try sorted(
            songs, mode: mode, ascending: ascending,
            shopSongIds: shopSongIds, scores: scores, chart: .lead
        )
    }

    /// Group sorted Shop rows as the source's first-seen quick-link buckets.
    ///
    /// - Parameters:
    ///   - sortedSongs: Catalogue songs already ordered by `.shop` and direction.
    ///   - offersById: Offers from a validated Shop response, including Leaving Tomorrow.
    /// - Returns: Nonempty buckets in first-seen order; one bucket needs no visible header.
    public static func shopSections(
        _ sortedSongs: [Song], offersById: [String: ShopSong]
    ) -> [SongShopSection] {
        var sections: [SongShopSection] = []
        for song in sortedSongs {
            let kind: SongShopSectionKind
            if let offer = offersById[song.songId] {
                kind = offer.leavingTomorrow ? .leavingTomorrow : .inShop
            } else {
                kind = .notInShop
            }
            if let index = sections.firstIndex(where: { $0.kind == kind }) {
                sections[index].songs.append(song)
            } else {
                sections.append(SongShopSection(kind: kind, songs: [song]))
            }
        }
        return sections
    }

    /// Group sorted Duration rows into the source's quick-link buckets.
    ///
    /// - Parameter sortedSongs: Catalogue songs already ordered by `.duration`.
    /// - Returns: Nonempty buckets in first-seen order; ascending duration keeps
    ///   `.unknown` (sorted as zero) first, descending keeps it last.
    public static func durationSections(_ sortedSongs: [Song]) -> [SongDurationSection] {
        var sections: [SongDurationSection] = []
        for song in sortedSongs {
            let bucket = SongDurationBucket(seconds: song.durationSeconds)
            if let index = sections.firstIndex(where: { $0.bucket == bucket }) {
                sections[index].songs.append(song)
            } else {
                sections.append(SongDurationSection(bucket: bucket, songs: [song]))
            }
        }
        return sections
    }

    /// Group sorted Year rows into decades plus "Unknown Year" (web quick-link buckets).
    ///
    /// - Parameter sortedSongs: Catalogue songs already ordered by `.year`.
    /// - Returns: Nonempty decades in first-seen order.
    public static func yearSections(_ sortedSongs: [Song]) -> [SongYearSection] {
        var sections: [SongYearSection] = []
        for song in sortedSongs {
            let decade = song.year.flatMap { $0 > 0 ? ($0 / 10) * 10 : nil }
            if let index = sections.firstIndex(where: { $0.decade == decade }) {
                sections[index].songs.append(song)
            } else {
                sections.append(SongYearSection(decade: decade, songs: [song]))
            }
        }
        return sections
    }

    /// Group rows sorted by a player mode into the web's quick-link buckets
    /// (`songQuickLinks.ts` `getScoreBucket` / `getPercentileBucket` / `getStarsBucket`).
    ///
    /// - Parameters:
    ///   - sortedSongs: Songs already ordered by `mode`.
    ///   - mode: ``SongSortMode/score``, ``SongSortMode/percentile`` or ``SongSortMode/stars``.
    ///   - chartScores: The same score map the sort used.
    /// - Returns: Nonempty buckets in first-seen order; empty for other modes.
    public static func scoreSections(
        _ sortedSongs: [Song], mode: SongSortMode, scores: SongSortScores?,
        chart: Instrument? = nil, now: Date = Date()
    ) -> [SongScoreSection] {
        let chart = chart ?? scores?.chart
        guard mode.needsScores || mode == .intensity else { return [] }
        var sections: [SongScoreSection] = []
        for song in sortedSongs {
            let bucket = SongScoreSection.bucket(
                for: song, score: chart.flatMap { scores?.score(song.songId, $0) },
                latestPlayed: scores?.latestPlayed(song.songId),
                chart: chart, mode: mode, now: now
            )
            if let index = sections.firstIndex(where: { $0.key == bucket.key }) {
                sections[index].songs.append(song)
            } else {
                sections.append(SongScoreSection(
                    key: bucket.key, label: bucket.label, spokenLabel: bucket.spoken, songs: [song]
                ))
            }
        }
        return sections
    }

    /// Temporary compatibility for the pre-R4 selected-player section tests and callers.
    @available(*, deprecated, message: "Pass a SongSortScores value")
    public static func scoreSections(
        _ sortedSongs: [Song], mode: SongSortMode,
        chartScores: [String: PlayerScore]
    ) -> [SongScoreSection] {
        var sections: [SongScoreSection] = []
        guard mode.group == .singleChart else { return sections }
        for song in sortedSongs {
            let bucket = SongScoreSection.bucket(
                for: song, score: chartScores[song.songId], latestPlayed: nil,
                chart: nil, mode: mode, now: Date()
            )
            if let index = sections.firstIndex(where: { $0.key == bucket.key }) {
                sections[index].songs.append(song)
            } else {
                sections.append(SongScoreSection(
                    key: bucket.key, label: bucket.label,
                    spokenLabel: bucket.spoken, songs: [song]
                ))
            }
        }
        return sections
    }

    private struct PreparedSong {
        let song: Song
        let score: PlayerScore?
        let latestPlayed: (Instrument, String)?
    }

    private static func primary(
        _ left: PreparedSong, _ right: PreparedSong,
        mode: SongSortMode, ascending: Bool,
        membership: Set<String>, chart: Instrument?,
        filteredChart: Instrument?
    ) -> ComparisonResult {
        switch mode {
        case .title:
            return left.song.title.localizedCompare(right.song.title)
        case .artist:
            return left.song.artist.localizedCompare(right.song.artist)
        case .year:
            return compare(left.song.year ?? 0, right.song.year ?? 0)
        case .duration:
            return compare(left.song.durationSeconds ?? 0, right.song.durationSeconds ?? 0)
        case .shop:
            let membership = compare(
                membership.contains(right.song.songId) ? 1 : 0,
                membership.contains(left.song.songId) ? 1 : 0
            )
            guard membership == .orderedSame else { return membership }
            if filteredChart != nil {
                let score = SongScoreSortKey.compare(left.score, right.score, mode: .score)
                guard score == .orderedSame else { return score }
            }
            let title = left.song.title.localizedCompare(right.song.title)
            guard title == .orderedSame else { return title }
            let artist = left.song.artist.localizedCompare(right.song.artist)
            guard artist == .orderedSame else { return artist }
            return compare(left.song.year ?? 0, right.song.year ?? 0)
        case .intensity:
            return compareMeasured(
                chart.flatMap { left.song.difficulty?.chartedValue(for: $0) },
                chart.flatMap { right.song.difficulty?.chartedValue(for: $0) },
                ascending: ascending
            ) ?? .orderedSame
        case .maxDistance, .maxScoreDiff:
            return compareMeasured(
                maxMetric(score: left.score, song: left.song, chart: chart, mode: mode),
                maxMetric(score: right.score, song: right.song, chart: chart, mode: mode),
                ascending: ascending
            ) ?? SongScoreSortKey.compare(left.score, right.score, mode: .score)
        case .lastPlayed:
            if filteredChart != nil {
                return SongScoreSortKey.compare(left.score, right.score, mode: mode)
            }
            return compareMeasured(
                left.latestPlayed?.1, right.latestPlayed?.1, ascending: ascending
            ) ?? .orderedSame
        default:
            return SongScoreSortKey.compare(left.score, right.score, mode: mode)
        }
    }

    private static func compareMeasured<T: Comparable>(
        _ left: T?, _ right: T?, ascending: Bool
    ) -> ComparisonResult? {
        switch (left, right) {
        case let (left?, right?):
            if left == right { return .orderedSame }
            return left < right ? .orderedAscending : .orderedDescending
        case (_?, nil):
            return ascending ? .orderedAscending : .orderedDescending
        case (nil, _?):
            return ascending ? .orderedDescending : .orderedAscending
        case (nil, nil):
            return nil
        }
    }

    private static func maxMetric(
        score: PlayerScore?, song: Song, chart: Instrument?, mode: SongSortMode
    ) -> Double? {
        guard let chart, let value = song.maxScore(for: chart),
              let score = score?.score, score > 0 else { return nil }
        if mode == .maxDistance {
            return Double(score) / Double(value)
        }
        return Double(score - value)
    }

    /// Compare numeric values without locale-dependent string conversion.
    ///
    /// - Parameters:
    ///   - left: First year or song duration.
    ///   - right: Second year or song duration.
    /// - Returns: Numeric comparison order.
    private static func compare(_ left: Int, _ right: Int) -> ComparisonResult {
        if left == right { return .orderedSame }
        return left < right ? .orderedAscending : .orderedDescending
    }
}
