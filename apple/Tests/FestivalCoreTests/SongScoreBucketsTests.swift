import Foundation
import Testing
@testable import FestivalCore

// MARK: - Fixtures

/// Four Lead-charted songs; `none` has no selected-player score.
private func bucketSongs() throws -> [Song] {
    let songs = try JSONDecoder().decode(SongsResponse.self, from: Data("""
    {"count":5,"songs":[
      {"songId":"gold","title":"Gold","artist":"Fixture","difficulty":{"guitar":4}},
      {"songId":"top1","title":"Top One","artist":"Fixture","difficulty":{"guitar":4}},
      {"songId":"mid","title":"Middle","artist":"Fixture","difficulty":{"guitar":3}},
      {"songId":"unranked","title":"Unranked","artist":"Fixture","difficulty":{"guitar":2}},
      {"songId":"none","title":"Absent","artist":"Fixture","difficulty":{"guitar":2}}
    ]}
    """.utf8))
    try songs.validate()
    return songs.songs
}

/// Compact Lead scores: gold stars at rank 30/1000 (Top 3%), five stars at 1/1000
/// (Top 1%), three stars at 400/1000 (Top 40%), and a scored row without a rank.
private func bucketScores() throws -> [String: [Instrument: PlayerScore]] {
    let player = try JSONDecoder().decode(PlayerProfileResponse.self, from: Data("""
    {"accountId":"fixture-buckets","displayName":"Fixture Buckets","totalScores":4,
     "scores":[
       {"si":"gold","ins":"01","sc":1250000,"fc":true,"st":6,"rk":30,"te":1000},
       {"si":"top1","ins":"01","sc":990000,"fc":false,"st":5,"rk":1,"te":1000},
       {"si":"mid","ins":"01","sc":420000,"fc":false,"st":3,"rk":400,"te":1000},
       {"si":"unranked","ins":"01","sc":45000,"fc":false,"st":1}
     ]}
    """.utf8))
    return try player.scoreIndex(requestedAccountId: "fixture-buckets")
}

private func leadScores(_ index: [String: [Instrument: PlayerScore]]) -> [String: PlayerScore] {
    index.compactMapValues { $0[.lead] }
}

private func leadSortScores(_ index: [String: [Instrument: PlayerScore]]) -> SongSortScores {
    SongSortScores(chart: .lead, visible: [.lead], index: index)
}

// MARK: - Buckets

@Test func starAndPercentileBucketsMatchTheWeb() throws {
    let lead = leadScores(try bucketScores())
    #expect(SongStarsBucket.key(for: lead["gold"]) == 6)
    #expect(SongStarsBucket.key(for: nil) == 0)
    #expect(SongPercentileBucket.key(for: lead["gold"]) == 3)
    #expect(SongPercentileBucket.key(for: lead["top1"]) == 1)
    #expect(SongPercentileBucket.key(for: lead["mid"]) == 40)
    // A score without a rank, or no score at all, is "No Score" (web bucket 0).
    #expect(SongPercentileBucket.key(for: lead["unranked"]) == 0)
    #expect(SongPercentileBucket.key(for: nil) == 0)
    #expect(SongStarsBucket.label(6) == "5 gold stars" && SongStarsBucket.label(1) == "1 star")
    #expect(SongPercentileBucket.label(0) == "No Score" && SongPercentileBucket.label(5) == "Top 5%")
}

// MARK: - Filters

@Test func bucketFiltersApplyOnlyToTheSongsInstrument() throws {
    let songs = try bucketSongs()
    let scores = try bucketScores()
    let visible: Set<Instrument> = [.lead, .drums]
    let goldOnly = SongPlayerScoreFilter().showingOnlyStars(6)
    #expect(goldOnly.isActive && goldOnly.hasBucketChecks)
    #expect(try goldOnly.filtered(
        songs, scoresBySong: scores, visibleInstruments: visible, selectedInstrument: .lead
    ).map(\.songId) == ["gold"])
    // Without one instrument the web skips bucket checks and keeps the saved choice.
    #expect(try goldOnly.filtered(
        songs, scoresBySong: scores, visibleInstruments: visible, selectedInstrument: nil
    ).count == songs.count)
    // A hidden Songs instrument is not a bucket chart either.
    #expect(try goldOnly.filtered(
        songs, scoresBySong: scores, visibleInstruments: [.drums], selectedInstrument: .lead
    ).count == songs.count)

    let noScoreHidden = SongPlayerScoreFilter().settingPercentile(0, included: false)
    #expect(try noScoreHidden.filtered(
        songs, scoresBySong: scores, visibleInstruments: visible, selectedInstrument: .lead
    ).map(\.songId) == ["gold", "top1", "mid"])
    let top1 = SongPlayerScoreFilter().showingOnlyPercentile(1)
    #expect(try top1.filtered(
        songs, scoresBySong: scores, visibleInstruments: visible, selectedInstrument: .lead
    ).map(\.songId) == ["top1"])
}

@Test func bucketFiltersCombineWithChartChecksAndFailClosed() throws {
    let songs = try bucketSongs()
    let scores = try bucketScores()
    let visible: Set<Instrument> = [.lead]
    let filter = SongPlayerScoreFilter(hasScores: [.lead]).settingStars(5, included: false)
    #expect(try filter.filtered(
        songs, scoresBySong: scores, visibleInstruments: visible, selectedInstrument: .lead
    ).map(\.songId) == ["gold", "mid", "unranked"])
    // Active bucket checks without an available score index are not "no scores".
    #expect(throws: FestivalAPIError.invalidPlayerProfile) {
        try SongPlayerScoreFilter().showingOnlyStars(6).filtered(
            songs, scoresBySong: nil, visibleInstruments: visible, selectedInstrument: .lead
        )
    }
    // The web skips bucket checks for a player with no scores at all.
    #expect(try SongPlayerScoreFilter().showingOnlyStars(6).filtered(
        songs, scoresBySong: [:], visibleInstruments: visible, selectedInstrument: .lead
    ).count == songs.count)
}

@Test func bucketEditsSelectAllClearAllAndCleaning() {
    let cleared = SongPlayerScoreFilter().settingAllStars(included: false)
    #expect(SongStarsBucket.keys.allSatisfy { !cleared.includesStars($0) })
    #expect(!cleared.settingAllStars(included: true).isActive)
    let percent = SongPlayerScoreFilter().settingAllPercentiles(included: false)
    #expect(SongPercentileBucket.keys.allSatisfy { !percent.includesPercentile($0) })
    #expect(percent.settingAllPercentiles(included: true) == SongPlayerScoreFilter())
    // Unknown keys never enter the saved value.
    #expect(SongPlayerScoreFilter().settingStars(9, included: false) == SongPlayerScoreFilter())
    #expect(SongPlayerScoreFilter().settingPercentile(7, included: false) == SongPlayerScoreFilter())
    #expect(SongPlayerScoreFilter(excludedStars: [9], excludedPercentiles: [7]) == SongPlayerScoreFilter())
    let both = SongPlayerScoreFilter(hasFCs: [.lead]).showingOnlyStars(3).showingOnlyPercentile(10)
    #expect(both.clearingBuckets == SongPlayerScoreFilter(hasFCs: [.lead]))
    // Bucket choices are not per-chart: hiding charts keeps them.
    #expect(both.scoped(to: []).hasBucketChecks)
}

@Test func bucketFiltersPersistBoundedAndKeepOlderBytes() throws {
    let chartsOnly = SongPlayerScoreFilter(hasScores: [.lead])
    #expect(String(decoding: try chartsOnly.encoded(), as: UTF8.self)
            == #"{"hasFCs":[],"hasScores":["Solo_Guitar"],"missingFCs":[],"missingScores":[]}"#)
    let withBuckets = chartsOnly.showingOnlyStars(6).settingPercentile(0, included: false)
    let bytes = try withBuckets.encoded()
    #expect(try SongPlayerScoreFilter.decodeSaved(bytes) == withBuckets)
    #expect(String(decoding: bytes, as: UTF8.self).contains(#""excludedPercentiles":[0]"#))
    // A bucket-only filter is active, so it is saved.
    #expect(!(try SongPlayerScoreFilter().showingOnlyPercentile(5).encoded()).isEmpty)
    for corrupt in [
        #"{"hasFCs":[],"hasScores":[],"missingFCs":[],"missingScores":[],"excludedStars":[7]}"#,
        #"{"hasFCs":[],"hasScores":[],"missingFCs":[],"missingScores":[],"excludedStars":[1,1]}"#,
        #"{"hasFCs":[],"hasScores":[],"missingFCs":[],"missingScores":[],"excludedPercentiles":[6]}"#,
        #"{"hasFCs":[],"hasScores":[],"missingFCs":[],"missingScores":[],"excludedPercentiles":"5"}"#,
    ] {
        #expect(throws: FestivalAPIError.invalidSongFilter) {
            try SongPlayerScoreFilter.decodeSaved(Data(corrupt.utf8))
        }
    }
}

// MARK: - Sorts

@Test func playerSortsOrderLikeTheWebAndNeedAScoreIndex() throws {
    let songs = try bucketSongs()
    let index = try bucketScores()
    let lead = leadSortScores(index)
    func order(_ mode: SongSortMode, _ ascending: Bool) throws -> [String] {
        try SongCatalogSort.sorted(
            songs, mode: mode, ascending: ascending, scores: lead, chart: .lead
        ).map(\.songId)
    }
    // Missing scores sort last ascending and (reversed, like `cmp * dir`) first descending.
    #expect(try order(.score, true) == ["unranked", "mid", "top1", "gold", "none"])
    #expect(try order(.score, false) == ["none", "gold", "top1", "mid", "unranked"])
    #expect(try order(.stars, true) == ["unranked", "mid", "top1", "gold", "none"])
    // Percentile: best rank fraction first; unranked scores after ranked ones.
    #expect(try order(.percentile, true) == ["top1", "gold", "mid", "unranked", "none"])
    #expect(throws: FestivalAPIError.invalidPlayerProfile) {
        try SongCatalogSort.sorted(songs, mode: .stars, ascending: true)
    }
    let instrumentModes = SongSortMode.singleChartModes.filter(\.needsChart)
    let catalogueChartModes = SongSortMode.catalogueModes.filter(\.needsChart)
    #expect(instrumentModes == [
        .score, .percentage, .percentile, .stars, .season,
        .intensity, .difficulty, .maxDistance, .maxScoreDiff,
    ])
    #expect(catalogueChartModes.isEmpty)
    #expect(SongSortMode.allCases.count
            == SongSortMode.catalogueModes.count
            + SongSortMode.playerModes.count
            + SongSortMode.singleChartModes.count)
    #expect(SongSortMode.playerModes.allSatisfy { $0.group == .player })
    #expect(SongSectionIndex.sections(songs, mode: .score).isEmpty)
}

@Test func playerSortSectionsUseTheWebQuickLinkBuckets() throws {
    let songs = try bucketSongs()
    let lead = leadSortScores(try bucketScores())
    let byScore = try SongCatalogSort.sorted(
        songs, mode: .score, ascending: false, scores: lead, chart: .lead
    )
    let scoreSections = SongCatalogSort.scoreSections(
        byScore, mode: .score, scores: lead, chart: .lead
    )
    #expect(scoreSections.map(\.label) == ["No Score", "1.2M+", "950k+", "400k+", "0+"])
    let byStars = try SongCatalogSort.sorted(
        songs, mode: .stars, ascending: true, scores: lead, chart: .lead
    )
    let starSections = SongCatalogSort.scoreSections(
        byStars, mode: .stars, scores: lead, chart: .lead
    )
    #expect(starSections.map(\.label) == ["1★", "3★", "5★", "6★", "No Score"])
    #expect(starSections.map(\.spokenLabel) == ["1 star", "3 stars", "5 stars", "Gold stars", "No Score"])
    let byPercentile = try SongCatalogSort.sorted(
        songs, mode: .percentile, ascending: true, scores: lead, chart: .lead
    )
    let percentileSections = SongCatalogSort.scoreSections(
        byPercentile, mode: .percentile, scores: lead, chart: .lead
    )
    #expect(percentileSections.map(\.label) == ["1%", "3%", "40%", "No Rank"])
    #expect(percentileSections.last?.songs.map(\.songId) == ["unranked", "none"])
    #expect(SongCatalogSort.scoreSections(
        byScore, mode: .title, scores: lead, chart: .lead
    ).isEmpty)
    #expect(SongScoreSection.compactNumber(2_000_000) == "2M")
    #expect(SongScoreSection.compactNumber(500) == "500")
}

// MARK: - Profile presets

@Test func starAndPercentilePresetsMatchTheWebUpdaters() {
    let visible: Set<Instrument> = [.lead, .bass]
    let busy = SongsSavedState(
        instrument: .bass, sortMode: .shop, sortAscending: false,
        generalFilter: SongGeneralFilter(shop: .availableOnly),
        playerFilter: SongPlayerScoreFilter(hasScores: [.lead, .bass]).showingOnlyPercentile(50)
    )
    let stars = SongsFilterPreset.stars(.lead, starKey: 6).applied(to: busy, visibleInstruments: visible)
    #expect(stars.instrument == .lead && stars.sortMode == .stars && stars.sortAscending)
    #expect(stars.playerFilter == SongPlayerScoreFilter(hasScores: [.bass]).showingOnlyStars(6))
    #expect(stars.generalFilter.shop == .availableOnly)

    let percentile = SongsFilterPreset.percentile(.lead, scoredOnly: false).applied(to: busy, visibleInstruments: visible)
    #expect(percentile.sortMode == .percentile && percentile.playerFilter == SongPlayerScoreFilter(hasScores: [.bass]))
    let scored = SongsFilterPreset.percentile(.lead, scoredOnly: true).applied(to: busy, visibleInstruments: visible)
    #expect(scored.playerFilter == SongPlayerScoreFilter(hasScores: [.lead, .bass]))

    // A bucket row keeps the saved sort mode and makes it ascending.
    let bucket = SongsFilterPreset.percentileBucket(.lead, percentile: 5).applied(to: busy, visibleInstruments: visible)
    #expect(bucket.sortMode == .shop && bucket.sortAscending && bucket.instrument == .lead)
    #expect(bucket.playerFilter == SongPlayerScoreFilter(hasScores: [.bass]).showingOnlyPercentile(5))

    // A chart hidden since the tile was drawn: all instruments, Title, no new choice.
    let hidden = SongsFilterPreset.stars(.drums, starKey: 5).applied(to: busy, visibleInstruments: visible)
    #expect(hidden.instrument == nil && hidden.sortMode == .title && !hidden.playerFilter.hasBucketChecks)
    #expect(SongsFilterPreset.percentileBucket(.bass, percentile: 1).instrument == .bass)

    #expect(PlayerStatLinks.instrumentStars(.lead, starKey: 4) == .songs(.stars(.lead, starKey: 4)))
    #expect(PlayerStatLinks.instrumentPercentile(.lead) == .songs(.percentile(.lead, scoredOnly: false)))
    #expect(PlayerStatLinks.percentileBucket(.lead, percentile: 10)
            == .songs(.percentileBucket(.lead, percentile: 10)))
    #expect(PlayerStatLinks.instrumentStars(.lead, starKey: 4).requiresSelection)
}

private func sortBucketScore(_ fields: String) throws -> PlayerScore {
    let profile = try JSONDecoder().decode(PlayerProfileResponse.self, from: Data(
        """
        {"accountId":"bucket-row","totalScores":1,
         "scores":[{"si":"bucket","ins":"01",\(fields)}]}
        """.utf8
    ))
    return try #require(profile.scores.first)
}

private func sortBucketSong(max: Int? = 100_000, intensity: Double? = 2) throws -> Song {
    let difficulty = intensity.map { #""guitar":\#($0)"# } ?? #""guitar":99"#
    let maxScores = max.map { #","maxScores":{"Solo_Guitar":\#($0)}"# } ?? ""
    return try #require(JSONDecoder().decode(SongsResponse.self, from: Data(
        """
        {"count":1,"songs":[{"songId":"bucket","title":"Bucket","artist":"Fixture",
          "difficulty":{\(difficulty)}\(maxScores)}]}
        """.utf8
    )).songs.first)
}

@Test func scoreSectionBoundariesMatchWebBuckets() throws {
    let now = try Date.ISO8601FormatStyle().parse("2026-12-01T12:00:00Z")
    let chart: Instrument = .lead
    func bucket(
        fields: String, mode: SongSortMode, max: Int? = 100_000,
        intensity: Double? = 2
    ) throws -> (key: String, label: String, spoken: String) {
        SongScoreSection.bucket(
            for: try sortBucketSong(max: max, intensity: intensity),
            score: try sortBucketScore(fields),
            latestPlayed: nil, chart: chart, mode: mode, now: now
        )
    }
    #expect(try bucket(fields: #""sc":100,"acc":1000"#, mode: .percentage).key == "100")
    #expect(try bucket(fields: #""sc":100,"acc":990"#, mode: .percentage).key == "99")
    #expect(try bucket(fields: #""sc":100,"acc":980"#, mode: .percentage).key == "98")
    #expect(try bucket(fields: #""sc":100,"acc":950"#, mode: .percentage).key == "95")
    #expect(try bucket(fields: #""sc":100,"acc":900"#, mode: .percentage).key == "90")
    #expect(try bucket(fields: #""sc":100,"acc":899"#, mode: .percentage).key == "lt90")
    #expect(try bucket(fields: #""sc":100"#, mode: .percentage).key == "no-score")
    #expect(try bucket(fields: #""sc":100,"fc":true"#, mode: .hasFC).spoken == "Full combo")
    #expect(try bucket(fields: #""sc":100,"sn":0"#, mode: .season).key == "no-season")
    #expect(try bucket(fields: #""sc":100,"dif":-1"#, mode: .difficulty).label == "Unknown Difficulty")
    #expect(try bucket(fields: #""sc":100"#, mode: .intensity, intensity: 2).key == "2")
    #expect(try bucket(fields: #""sc":100"#, mode: .intensity, intensity: nil).key == "unknown")
    #expect(try bucket(fields: #""sc":100000"#, mode: .maxDistance).key == "100")
    #expect(try bucket(fields: #""sc":99000"#, mode: .maxDistance).key == "99")
    #expect(try bucket(fields: #""sc":98000"#, mode: .maxDistance).key == "98")
    #expect(try bucket(fields: #""sc":95000"#, mode: .maxDistance).key == "95")
    #expect(try bucket(fields: #""sc":90000"#, mode: .maxDistance).key == "90")
    #expect(try bucket(fields: #""sc":89999"#, mode: .maxDistance).key == "lt90")
    #expect(try bucket(fields: #""sc":1"#, mode: .maxDistance, max: nil).key == "max-unavailable")
    #expect(try bucket(fields: #""sc":0"#, mode: .maxDistance).key == "no-score")
    #expect(try bucket(fields: #""sc":100000"#, mode: .maxScoreDiff).key == "max")
    #expect(try bucket(fields: #""sc":99000"#, mode: .maxScoreDiff).key == "lt1k")
    #expect(try bucket(fields: #""sc":98999"#, mode: .maxScoreDiff).key == "lt5k")
    #expect(try bucket(fields: #""sc":94999"#, mode: .maxScoreDiff).key == "lt10k")
    #expect(try bucket(fields: #""sc":89999"#, mode: .maxScoreDiff).key == "lt25k")
    #expect(try bucket(fields: #""sc":74999"#, mode: .maxScoreDiff).key == "lt50k")
    #expect(try bucket(fields: #""sc":49999"#, mode: .maxScoreDiff).key == "gte50k")
}

@Test func lastPlayedScoreSectionsUseDeterministicDayBoundaries() throws {
    let song = try sortBucketSong()
    let score = try sortBucketScore(#""sc":1"#)
    let now = try Date.ISO8601FormatStyle().parse("2026-12-31T12:00:00Z")
    func key(_ date: String?) -> String {
        SongScoreSection.bucket(
            for: song, score: score, latestPlayed: date.map { (.lead, $0) },
            chart: nil, mode: .lastPlayed, now: now
        ).key
    }
    #expect(key("2026-12-31T11:00:00Z") == "today")
    #expect(key("2026-12-25T12:00:00Z") == "week")
    #expect(key("2026-12-01T12:00:00Z") == "month")
    #expect(key("2026-12-01T11:00:00Z") == "month")
    #expect(key("2026-01-01T12:00:00Z") == "year")
    #expect(key("2025-12-30T12:00:00Z") == "older")
    #expect(key(nil) == "never")
}

// MARK: - Season and intensity

/// Seasons: `gold`/`top1` in season 3, `mid` in season 5, `unranked` without one.
private func seasonScores() throws -> [String: [Instrument: PlayerScore]] {
    let player = try JSONDecoder().decode(PlayerProfileResponse.self, from: Data("""
    {"accountId":"fixture-seasons","displayName":"Fixture Seasons","totalScores":4,
     "scores":[
       {"si":"gold","ins":"01","sc":100,"sn":3},
       {"si":"top1","ins":"01","sc":90,"sn":3},
       {"si":"mid","ins":"01","sc":80,"sn":5},
       {"si":"unranked","ins":"01","sc":70}
     ]}
    """.utf8))
    return try player.scoreIndex(requestedAccountId: "fixture-seasons")
}

@Test func seasonAndIntensityBucketsMatchTheWeb() throws {
    let songs = try bucketSongs()
    let scores = try seasonScores()
    #expect(SongSeasonBucket.keys(in: scores) == [3, 5, 0])
    #expect(SongSeasonBucket.label(0) == "No Score" && SongSeasonBucket.label(5) == "Season 5")
    let noSeason3 = SongPlayerScoreFilter().setting(.season, 3, included: false)
    #expect(try noSeason3.filtered(
        songs, scoresBySong: scores, visibleInstruments: [.lead], selectedInstrument: .lead
    ).map(\.songId) == ["mid", "unranked", "none"])
    // Guitar intensities 4, 4, 3, 2, 2 → buckets 5, 5, 4, 3, 3.
    #expect(songs.map { SongIntensityBucket.key(for: $0, instrument: .lead) } == [5, 5, 4, 3, 3])
    #expect(SongIntensityBucket.key(for: songs[0], instrument: .bass) == 0)
    let onlyFour = SongPlayerScoreFilter().settingExcluded(.intensity, Set(SongIntensityBucket.keys).subtracting([4]))
    // Intensity reads the song, so it applies even for a player with no scores.
    #expect(try onlyFour.filtered(
        songs, scoresBySong: [:], visibleInstruments: [.lead], selectedInstrument: .lead
    ).map(\.songId) == ["mid"])
    #expect(onlyFour.clearingBuckets == SongPlayerScoreFilter())
    #expect(SongBucketKind.season.accepts(999) && !SongBucketKind.season.accepts(1_000))
    #expect(!SongBucketKind.intensity.accepts(8) && SongBucketKind.intensity.needsScores == false)
    let saved = try noSeason3.settingExcluded(.intensity, [0]).encoded()
    #expect(try SongPlayerScoreFilter.decodeSaved(saved) == noSeason3.settingExcluded(.intensity, [0]))
    #expect(throws: FestivalAPIError.invalidSongFilter) {
        try SongPlayerScoreFilter.decodeSaved(Data(
            #"{"hasFCs":[],"hasScores":[],"missingFCs":[],"missingScores":[],"excludedIntensities":[9]}"#.utf8
        ))
    }
}
