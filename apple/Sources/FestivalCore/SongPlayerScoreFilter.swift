import Foundation

/// The source's four independent score and full-combo checks for each solo chart.
public enum SongScoreFilterKind: String, CaseIterable, Identifiable, Sendable {
    case missingScores
    case hasScores
    case missingFCs
    case hasFCs

    public var id: String { rawValue }
}

/// Selected-player song predicates persisted separately from public Shop filters.
public struct SongPlayerScoreFilter: Codable, Equatable, Sendable {
    public static var storageKey: String { PagePreferences.songsPlayerScoreFilter.primaryKey }

    public private(set) var missingScores: Set<Instrument>
    public private(set) var hasScores: Set<Instrument>
    public private(set) var missingFCs: Set<Instrument>
    public private(set) var hasFCs: Set<Instrument>
    /// Hidden star buckets (``SongStarsBucket/keys``) on the Songs instrument; empty
    /// shows every bucket (web `starsFilter` entries set to `false`).
    public private(set) var excludedStars: Set<Int>
    /// Hidden percentile buckets (``SongPercentileBucket/keys``) on the Songs
    /// instrument (web `percentileFilter` entries set to `false`).
    public private(set) var excludedPercentiles: Set<Int>
    /// Hidden season buckets (web `seasonFilter`; 0 is "No Score").
    public private(set) var excludedSeasons: Set<Int>
    /// Hidden intensity buckets (``SongIntensityBucket/keys``, web `difficultyFilter`).
    public private(set) var excludedIntensities: Set<Int>
    /// Charts whose **Over CHOpt Threshold** check is on (web `overThreshold`): only
    /// songs with a score above the CHOpt ceiling at the leeway, which Songs then shows
    /// raw. Inert while Settings › Filter Invalid Scores is off.
    public private(set) var overThreshold: Set<Instrument>

    private enum CodingKeys: String, CodingKey {
        case missingScores, hasScores, missingFCs, hasFCs
        case excludedStars, excludedPercentiles, excludedSeasons, excludedIntensities
        case overThreshold
    }

    /// Start with independent chart sets, including an inactive empty default.
    ///
    /// - Parameters:
    ///   - missingScores: Charted instruments requiring no positive score.
    ///   - hasScores: Charted instruments requiring a positive score.
    ///   - missingFCs: Charted instruments without an explicit full-combo flag.
    ///   - hasFCs: Charted instruments with an explicit full-combo flag.
    ///   - excludedStars: Hidden star buckets on the Songs instrument (unknown keys dropped).
    ///   - excludedPercentiles: Hidden percentile buckets on the Songs instrument
    ///     (unknown keys dropped).
    ///   - overThreshold: Charts requiring a score above the CHOpt ceiling.
    public init(
        missingScores: Set<Instrument> = [], hasScores: Set<Instrument> = [],
        missingFCs: Set<Instrument> = [], hasFCs: Set<Instrument> = [],
        excludedStars: Set<Int> = [], excludedPercentiles: Set<Int> = [],
        excludedSeasons: Set<Int> = [], excludedIntensities: Set<Int> = [],
        overThreshold: Set<Instrument> = []
    ) {
        self.overThreshold = overThreshold
        self.missingScores = missingScores
        self.hasScores = hasScores
        self.missingFCs = missingFCs
        self.hasFCs = hasFCs
        self.excludedStars = excludedStars.filter(SongBucketKind.stars.accepts)
        self.excludedPercentiles = excludedPercentiles.filter(SongBucketKind.percentile.accepts)
        self.excludedSeasons = excludedSeasons.filter(SongBucketKind.season.accepts)
        self.excludedIntensities = excludedIntensities.filter(SongBucketKind.intensity.accepts)
    }

    public var isActive: Bool {
        !missingScores.isEmpty || !hasScores.isEmpty
            || !missingFCs.isEmpty || !hasFCs.isEmpty
            || !overThreshold.isEmpty
            || hasBucketChecks
    }

    /// The filter without Over CHOpt Threshold checks, which apply only while Settings ›
    /// Filter Invalid Scores is on (the saved choice is kept for when it is).
    public var clearingOverThreshold: Self {
        var updated = self
        updated.overThreshold = []
        return updated
    }

    /// Whether one chart's Over CHOpt Threshold check is on.
    ///
    /// - Parameter instrument: Chart.
    /// - Returns: True when on.
    public func containsOverThreshold(_ instrument: Instrument) -> Bool {
        overThreshold.contains(instrument)
    }

    /// Turn one chart's Over CHOpt Threshold check on or off.
    ///
    /// - Parameters:
    ///   - instrument: Chart.
    ///   - enabled: New value.
    /// - Returns: The updated filter.
    public func settingOverThreshold(_ instrument: Instrument, enabled: Bool) -> Self {
        var updated = self
        if enabled { updated.overThreshold.insert(instrument) } else { updated.overThreshold.remove(instrument) }
        return updated
    }

    /// Whether every visible chart's Over CHOpt Threshold check is on (web global toggle).
    ///
    /// - Parameter visibleInstruments: Settings-visible charts.
    /// - Returns: True when all are on.
    public func allVisibleOverThreshold(visibleInstruments: Set<Instrument>) -> Bool {
        !visibleInstruments.isEmpty && visibleInstruments.isSubset(of: overThreshold)
    }

    /// The global Over CHOpt Threshold toggle across the visible charts only.
    ///
    /// - Parameters:
    ///   - visibleInstruments: Settings-visible charts.
    ///   - enabled: New value.
    /// - Returns: The updated filter.
    public func settingAllOverThreshold(visibleInstruments: Set<Instrument>, enabled: Bool) -> Self {
        visibleInstruments.reduce(self) { $0.settingOverThreshold($1, enabled: enabled) }
    }

    /// Whether a stars or percentile bucket is hidden. These checks read the Songs
    /// instrument's score only, so they apply only while Songs shows one instrument
    /// (the web skips them without one, keeping the saved choice).
    public var hasBucketChecks: Bool {
        SongBucketKind.allCases.contains { !excluded($0).isEmpty }
    }

    /// Hidden keys of one bucket filter.
    ///
    /// - Parameter kind: Season, percentile, stars or intensity.
    /// - Returns: The excluded keys.
    public func excluded(_ kind: SongBucketKind) -> Set<Int> {
        switch kind {
        case .season: excludedSeasons
        case .percentile: excludedPercentiles
        case .stars: excludedStars
        case .intensity: excludedIntensities
        }
    }

    /// Whether one bucket is shown.
    ///
    /// - Parameters:
    ///   - kind: Bucket filter.
    ///   - key: Bucket key.
    /// - Returns: False once hidden.
    public func includes(_ kind: SongBucketKind, _ key: Int) -> Bool {
        !excluded(kind).contains(key)
    }

    /// Replace one bucket filter's hidden keys (unknown keys dropped).
    ///
    /// - Parameters:
    ///   - kind: Bucket filter.
    ///   - keys: New hidden keys.
    /// - Returns: The updated filter.
    public func settingExcluded(_ kind: SongBucketKind, _ keys: Set<Int>) -> Self {
        var updated = self
        let valid = keys.filter(kind.accepts)
        switch kind {
        case .season: updated.excludedSeasons = valid
        case .percentile: updated.excludedPercentiles = valid
        case .stars: updated.excludedStars = valid
        case .intensity: updated.excludedIntensities = valid
        }
        return updated
    }

    /// Show or hide one bucket.
    ///
    /// - Parameters:
    ///   - kind: Bucket filter.
    ///   - key: Bucket key; unknown keys are ignored.
    ///   - included: New value.
    /// - Returns: The updated filter.
    public func setting(_ kind: SongBucketKind, _ key: Int, included: Bool) -> Self {
        guard kind.accepts(key) else { return self }
        var keys = excluded(kind)
        if included { keys.remove(key) } else { keys.insert(key) }
        return settingExcluded(kind, keys)
    }

    // MARK: - Stars and percentile buckets

    /// Whether a star bucket is shown.
    ///
    /// - Parameter key: One of ``SongStarsBucket/keys``.
    /// - Returns: False once the bucket is hidden.
    public func includesStars(_ key: Int) -> Bool { !excludedStars.contains(key) }

    /// Whether a percentile bucket is shown.
    ///
    /// - Parameter key: One of ``SongPercentileBucket/keys``.
    /// - Returns: False once the bucket is hidden.
    public func includesPercentile(_ key: Int) -> Bool { !excludedPercentiles.contains(key) }

    /// Show or hide one star bucket.
    ///
    /// - Parameters:
    ///   - key: One of ``SongStarsBucket/keys``; other values are ignored.
    ///   - included: New value.
    /// - Returns: The updated filter.
    public func settingStars(_ key: Int, included: Bool) -> Self {
        setting(.stars, key, included: included)
    }

    /// Show or hide one percentile bucket.
    ///
    /// - Parameters:
    ///   - key: One of ``SongPercentileBucket/keys``; other values are ignored.
    ///   - included: New value.
    /// - Returns: The updated filter.
    public func settingPercentile(_ key: Int, included: Bool) -> Self {
        setting(.percentile, key, included: included)
    }

    /// The web's Select All / Clear All for the star buckets.
    ///
    /// - Parameter included: True shows every bucket, false hides every bucket.
    /// - Returns: The updated filter.
    public func settingAllStars(included: Bool) -> Self {
        var updated = self
        updated.excludedStars = included ? [] : Set(SongStarsBucket.keys)
        return updated
    }

    /// The web's Select All / Clear All for the percentile buckets.
    ///
    /// - Parameter included: True shows every bucket, false hides every bucket.
    /// - Returns: The updated filter.
    public func settingAllPercentiles(included: Bool) -> Self {
        var updated = self
        updated.excludedPercentiles = included ? [] : Set(SongPercentileBucket.keys)
        return updated
    }

    /// Show only one star bucket (web `buildStarFilter`), clearing the percentile buckets.
    ///
    /// - Parameter key: The star bucket to keep.
    /// - Returns: The updated filter.
    public func showingOnlyStars(_ key: Int) -> Self {
        var updated = self
        updated.excludedStars = Set(SongStarsBucket.keys).subtracting([key])
        return updated
    }

    /// Show only one percentile bucket (web `buildPercentileFilter`).
    ///
    /// - Parameter key: The percentile threshold to keep.
    /// - Returns: The updated filter.
    public func showingOnlyPercentile(_ key: Int) -> Self {
        var updated = self
        updated.excludedPercentiles = Set(SongPercentileBucket.keys).subtracting([key])
        return updated
    }

    /// The filter without any stars or percentile bucket choice (web `cleanFilters`).
    public var clearingBuckets: Self {
        SongBucketKind.allCases.reduce(self) { $0.settingExcluded($1, []) }
    }

    /// Check one source toggle without conflating scored with full combo.
    ///
    /// - Parameters:
    ///   - kind: Score or full-combo requirement.
    ///   - instrument: Visible chart associated with the toggle.
    /// - Returns: Whether the specified condition is selected.
    public func contains(_ kind: SongScoreFilterKind, for instrument: Instrument) -> Bool {
        switch kind {
        case .missingScores: missingScores.contains(instrument)
        case .hasScores: hasScores.contains(instrument)
        case .missingFCs: missingFCs.contains(instrument)
        case .hasFCs: hasFCs.contains(instrument)
        }
    }

    /// Set a condition without silently disabling a potentially independent one.
    ///
    /// - Parameters:
    ///   - kind: Requirement to edit.
    ///   - instrument: A solo chart, whether currently shown or hidden in Settings.
    ///   - enabled: New draft value.
    /// - Returns: A new filter value leaving the other three sets unchanged.
    public func setting(
        _ kind: SongScoreFilterKind, for instrument: Instrument, enabled: Bool
    ) -> Self {
        var updated = self
        switch kind {
        case .missingScores:
            if enabled { updated.missingScores.insert(instrument) }
            else { updated.missingScores.remove(instrument) }
        case .hasScores:
            if enabled { updated.hasScores.insert(instrument) }
            else { updated.hasScores.remove(instrument) }
        case .missingFCs:
            if enabled { updated.missingFCs.insert(instrument) }
            else { updated.missingFCs.remove(instrument) }
        case .hasFCs:
            if enabled { updated.hasFCs.insert(instrument) }
            else { updated.hasFCs.remove(instrument) }
        }
        return updated
    }

    /// Match the source's global switch across only currently visible charts.
    ///
    /// - Parameters:
    ///   - kind: Global score or full-combo condition.
    ///   - visibleInstruments: Enabled solo charts in Settings.
    /// - Returns: Whether every visible chart has this condition.
    public func allVisible(
        _ kind: SongScoreFilterKind, visibleInstruments: Set<Instrument>
    ) -> Bool {
        !visibleInstruments.isEmpty
            && visibleInstruments.allSatisfy { contains(kind, for: $0) }
    }

    /// Apply a global draft change without erasing hidden saved chart choices.
    ///
    /// - Parameters:
    ///   - kind: Global score or full-combo requirement.
    ///   - visibleInstruments: Enabled solo charts in Settings.
    ///   - enabled: Whether to set or clear the condition.
    /// - Returns: Updated filter with only the visible chart choices changed.
    public func settingAll(
        _ kind: SongScoreFilterKind,
        visibleInstruments: Set<Instrument>, enabled: Bool
    ) -> Self {
        visibleInstruments.reduce(self) {
            $0.setting(kind, for: $1, enabled: enabled)
        }
    }

    /// Ignore saved hidden-chart checks until that chart becomes visible again.
    ///
    /// - Parameter visibleInstruments: Currently enabled Settings instruments.
    /// - Returns: Filter restricted to that set without mutating the saved choice.
    public func scoped(to visibleInstruments: Set<Instrument>) -> Self {
        Self(
            missingScores: missingScores.intersection(visibleInstruments),
            hasScores: hasScores.intersection(visibleInstruments),
            missingFCs: missingFCs.intersection(visibleInstruments),
            hasFCs: hasFCs.intersection(visibleInstruments),
            excludedStars: excludedStars,
            excludedPercentiles: excludedPercentiles,
            excludedSeasons: excludedSeasons,
            excludedIntensities: excludedIntensities,
            overThreshold: overThreshold.intersection(visibleInstruments)
        )
    }

    /// Whether a saved FC check needs a flag omitted from a valid substitute.
    ///
    /// - Parameters:
    ///   - songs: The matching catalogue.
    ///   - rawScores: Published scores before invalid-score substitution.
    ///   - leeway: The active invalid-score threshold.
    ///   - visibleInstruments: Currently enabled Settings instruments.
    ///   - selectedInstrument: Optional active Songs chart filter.
    /// - Returns: True when neither Has FC nor Missing FC can be evaluated safely.
    public func hasUnsupportedFullCombo(
        in songs: [Song], rawScores: [String: [Instrument: PlayerScore]], leeway: Double,
        visibleInstruments: Set<Instrument>, selectedInstrument: Instrument?
    ) -> Bool {
        var charts = missingFCs.union(hasFCs).intersection(visibleInstruments).subtracting(overThreshold)
        if let selectedInstrument { charts.formIntersection([selectedInstrument]) }
        guard !charts.isEmpty else { return false }
        return songs.contains { song in
            guard let scores = rawScores[song.songId] else { return false }
            return charts.contains { chart in
                guard let score = scores[chart], song.supports(chart),
                      InvalidScorePolicy.isInvalid(score, song: song, leeway: leeway) else { return false }
                return InvalidScorePolicy.resolve([chart: score], song: song, leeway: leeway)
                    .scores[chart]?.hasUnknownFallbackCombo == true
            }
        }
    }

    /// Apply OR across charted instruments and AND within each chart's independent checks,
    /// then (with one Songs instrument) the stars and percentile buckets.
    ///
    /// - Parameters:
    ///   - songs: Search- and chart-filtered catalogue rows.
    ///   - scoresBySong: Available, matching-publication selected-player index; nil is unavailable.
    ///   - visibleInstruments: Settings-enabled solo charts.
    ///   - selectedInstrument: Optional active Songs chart filter.
    ///   - overThresholdLeeway: The Settings leeway while Filter Invalid Scores is on;
    ///     nil leaves Over CHOpt Threshold checks inert (web `filterInvalidScoresEnabled`).
    /// - Returns: Rows matching at least one active chart and every bucket check,
    ///   preserving source order.
    /// - Throws: `FestivalAPIError.invalidPlayerProfile` when active checks lack scores
    ///   or an applicable FC predicate cannot evaluate a fallback.
    public func filtered(
        _ songs: [Song],
        scoresBySong: [String: [Instrument: PlayerScore]]?,
        visibleInstruments: Set<Instrument>,
        selectedInstrument: Instrument?,
        overThresholdLeeway: Double? = nil
    ) throws -> [Song] {
        var scoped = scoped(to: visibleInstruments)
        if overThresholdLeeway == nil { scoped = scoped.clearingOverThreshold }
        let charts = Instrument.allCases.filter { chart in
            (selectedInstrument == nil || selectedInstrument == chart)
                && (scoped.missingScores.contains(chart)
                    || scoped.hasScores.contains(chart)
                    || scoped.missingFCs.contains(chart)
                    || scoped.hasFCs.contains(chart)
                    || scoped.overThreshold.contains(chart))
        }
        // Bucket checks read one chart: only with a visible Songs instrument (web
        // `effectiveInstrument != null`).
        let bucketChart = hasBucketChecks
            ? selectedInstrument.flatMap { visibleInstruments.contains($0) ? $0 : nil } : nil
        guard !charts.isEmpty || bucketChart != nil else { return songs }
        guard let scoresBySong else { throw FestivalAPIError.invalidPlayerProfile }
        if charts.contains(where: { chart in
            (scoped.missingFCs.contains(chart) || scoped.hasFCs.contains(chart))
                && !scoped.overThreshold.contains(chart)
                && songs.contains {
                    scoresBySong[$0.songId]?[chart]?.hasUnknownFallbackCombo == true && $0.supports(chart)
                }
        }) {
            throw FestivalAPIError.invalidPlayerProfile
        }
        let chartMatched = charts.isEmpty ? songs : scoped.chartFiltered(
            songs, charts: charts, scoresBySong: scoresBySong, leeway: overThresholdLeeway ?? 0
        )
        guard let bucketChart else { return chartMatched }
        // The web skips score-based bucket checks for a player with no scores at all;
        // intensity reads the song and always applies.
        let scoreBuckets = !scoresBySong.isEmpty
        return chartMatched.filter { song in
            let score = scoresBySong[song.songId]?[bucketChart]
            if scoreBuckets {
                guard includes(.season, SongSeasonBucket.key(for: score)),
                      includesPercentile(SongPercentileBucket.key(for: score)),
                      includesStars(SongStarsBucket.key(for: score)) else { return false }
            }
            return includes(.intensity, SongIntensityBucket.key(for: song, instrument: bucketChart))
        }
    }

    /// The four per-chart checks, OR across `charts`.
    ///
    /// - Parameters:
    ///   - songs: Rows to filter.
    ///   - charts: Charts with at least one active check.
    ///   - scoresBySong: Selected-player index.
    ///   - leeway: Settings leeway for the Over CHOpt Threshold check.
    /// - Returns: Rows matching at least one chart.
    private func chartFiltered(
        _ songs: [Song], charts: [Instrument], scoresBySong: [String: [Instrument: PlayerScore]],
        leeway: Double
    ) -> [Song] {
        let scoped = self
        return songs.filter { song in
            charts.contains { chart in
                guard song.supports(chart) else { return false }
                let score = scoresBySong[song.songId]?[chart]
                let scored = (score?.score ?? 0) > 0
                let fullCombo = score?.isFullCombo == true
                let scoreChecks = scoped.missingScores.contains(chart)
                    || scoped.hasScores.contains(chart)
                let comboChecks = scoped.missingFCs.contains(chart)
                    || scoped.hasFCs.contains(chart)
                let scoreMatches = !scoreChecks
                    || (scoped.missingScores.contains(chart) && !scored)
                    || (scoped.hasScores.contains(chart) && scored)
                let comboMatches = !comboChecks
                    || (scoped.missingFCs.contains(chart) && !fullCombo)
                    || (scoped.hasFCs.contains(chart) && fullCombo)
                let overMatches = !scoped.overThreshold.contains(chart)
                    || (scored && InvalidScorePolicy.exceedsThreshold(
                        score: score?.score ?? 0, maxScore: song.maxScore(for: chart), leeway: leeway
                    ))
                return scoreMatches && comboMatches && overMatches
            }
        }
    }

    // MARK: - Saved preferences

    /// Decode only bounded, canonical chart names; corrupt preferences require explicit Reset.
    ///
    /// - Parameter data: Saved app-only filter JSON, empty for the default.
    /// - Returns: A validated, typed filter without mutating user preferences.
    /// - Throws: `FestivalAPIError.invalidSongFilter` for malformed or oversized bytes.
    public static func decodeSaved(_ data: Data) throws -> Self {
        guard !data.isEmpty else { return Self() }
        guard data.count <= 4_096 else { throw FestivalAPIError.invalidSongFilter }
        do {
            return try JSONDecoder().decode(Self.self, from: data)
        } catch {
            throw FestivalAPIError.invalidSongFilter
        }
    }

    /// Store four chart sets in stable service order, or no bytes for defaults.
    ///
    /// - Returns: Valid JSON with sorted keys and deterministic chart arrays.
    /// - Throws: Encoder failure, which must leave applied Settings unchanged.
    public func encoded() throws -> Data {
        guard isActive else { return Data() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }

    /// Reject duplicate or unknown charts instead of silently reducing the saved predicates.
    ///
    /// - Parameter decoder: Bounded saved-preference JSON decoder.
    /// - Throws: Invalid arrays, chart identifiers or duplicate entries.
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let missing = try fields.decode([Instrument].self, forKey: .missingScores)
        let scored = try fields.decode([Instrument].self, forKey: .hasScores)
        let missingCombo = try fields.decode([Instrument].self, forKey: .missingFCs)
        let combos = try fields.decode([Instrument].self, forKey: .hasFCs)
        // Added later (stars/percentile filters): absent in older saved filters.
        var buckets: [SongBucketKind: [Int]] = [:]
        for kind in SongBucketKind.allCases {
            let keys = try fields.decodeIfPresent([Int].self, forKey: Self.codingKey(kind)) ?? []
            guard Set(keys).count == keys.count, keys.allSatisfy(kind.accepts) else {
                throw FestivalAPIError.invalidSongFilter
            }
            buckets[kind] = keys
        }
        let over = try fields.decodeIfPresent([Instrument].self, forKey: .overThreshold) ?? []
        guard Set(missing).count == missing.count,
              Set(over).count == over.count,
              Set(scored).count == scored.count,
              Set(missingCombo).count == missingCombo.count,
              Set(combos).count == combos.count else {
            throw FestivalAPIError.invalidSongFilter
        }
        self.init(
            missingScores: Set(missing), hasScores: Set(scored),
            missingFCs: Set(missingCombo), hasFCs: Set(combos),
            excludedStars: Set(buckets[.stars] ?? []),
            excludedPercentiles: Set(buckets[.percentile] ?? []),
            excludedSeasons: Set(buckets[.season] ?? []),
            excludedIntensities: Set(buckets[.intensity] ?? []),
            overThreshold: Set(over)
        )
    }

    /// Encode only stable, validated service identifiers for reproducible preferences.
    ///
    /// - Parameter encoder: Saved-preference JSON encoder.
    /// - Throws: A failure to serialize the typed chart sets.
    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(Instrument.allCases.filter(missingScores.contains), forKey: .missingScores)
        try fields.encode(Instrument.allCases.filter(hasScores.contains), forKey: .hasScores)
        try fields.encode(Instrument.allCases.filter(missingFCs.contains), forKey: .missingFCs)
        try fields.encode(Instrument.allCases.filter(hasFCs.contains), forKey: .hasFCs)
        // Omitted when empty so filters without bucket choices keep their older bytes.
        for kind in SongBucketKind.allCases where !excluded(kind).isEmpty {
            try fields.encode(excluded(kind).sorted(), forKey: Self.codingKey(kind))
        }
        if !overThreshold.isEmpty {
            try fields.encode(Instrument.allCases.filter(overThreshold.contains), forKey: .overThreshold)
        }
    }

    /// Saved-preference key of one bucket filter.
    private static func codingKey(_ kind: SongBucketKind) -> CodingKeys {
        switch kind {
        case .season: .excludedSeasons
        case .percentile: .excludedPercentiles
        case .stars: .excludedStars
        case .intensity: .excludedIntensities
        }
    }
}
