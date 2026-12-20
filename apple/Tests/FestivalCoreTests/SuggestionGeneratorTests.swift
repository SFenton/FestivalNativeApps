import Foundation
import Testing
@testable import FestivalCore

private func bandScore(_ song: String, accuracy: Int? = 95, stars: Int? = 5,
                       fc: Bool? = false, rank: Int = 1, total: Int = 10, percentile: Double = 4.5,
                       season: Int? = 1) throws -> BandSongPerformanceEntry {
    var object: [String: Any] = ["songId": song, "rank": rank, "totalEntries": total, "percentile": percentile, "score": 100]
    if let accuracy { object["accuracy"] = accuracy }; if let stars { object["stars"] = stars }
    if let fc { object["isFullCombo"] = fc }; if let season { object["season"] = season }
    return try JSONDecoder().decode(BandSongPerformanceEntry.self, from: JSONSerialization.data(withJSONObject: object))
}

@Test func bandAdapterNormalizesKnownScoresAndPercentilePrecedence() throws {
    let songs = try ["nil", "zero", "one", "percent", "raw", "fallback"].map { try fixtureSong($0) }
    let rows = try [bandScore("nil", accuracy: nil), bandScore("zero", accuracy: 0), bandScore("one", accuracy: 1),
        bandScore("percent", accuracy: 95), bandScore("raw", accuracy: 965_000),
        bandScore("fallback", percentile: 0, season: nil), bandScore("unknown")]
    let index = SuggestionBandAdapter.scoresIndex(from: Dictionary(uniqueKeysWithValues: rows.map { ($0.songId, $0) }), songs: songs)
    #expect(index["unknown"] == nil)
    #expect(index["nil"]?[.lead]?.accuracy == nil)
    #expect(index["zero"]?[.lead]?.accuracy == nil)
    #expect(index["one"]?[.lead]?.accuracy == 1_000_000)
    #expect(index["percent"]?[.lead]?.accuracy == 950_000)
    #expect(index["raw"]?[.lead]?.accuracy == 965_000)
    #expect(index["fallback"]?[.lead]?.percentile == 10)
    #expect(index["percent"]?[.lead]?.percentile == 4.5)
    #expect(index["percent"]?[.lead]?.isValid == true)
    #expect(index["percent"]?[.lead]?.instrument == .lead)
}

@Test func bandPipelinesUseWebCopyAndExplicitPercentile() throws {
    let songs = try ["unplayed", "fc", "stars", "push", "rank", "stale"].map { try fixtureSong($0) }
    let rows = try [
        bandScore("fc", accuracy: 95, stars: 5), bandScore("stars", accuracy: 80, stars: 3),
        bandScore("push", accuracy: 50, stars: 6, fc: true, rank: 1, total: 10, percentile: 4.5),
        bandScore("rank", accuracy: 50, stars: 6, fc: true, rank: 3, total: 10, percentile: 0),
        bandScore("stale", accuracy: 50, stars: 6, fc: true, rank: 0, total: 0, percentile: 0, season: 1),
    ]
    let performances = Dictionary(uniqueKeysWithValues: rows.map { ($0.songId, $0) })
    let generator = SuggestionGenerator(options: .init(seed: 7, disableSkipping: true, fixedDisplayCount: 6, currentSeason: 2, mode: .band()))
    generator.setBandSource(songs: songs, bandScores: performances, bandComboId: nil)
    let all = generator.getNext(20)
    #expect(Set(all.map(\.key)) == ["band_unplayed", "band_near_fc", "band_star_progress", "band_pct_push", "band_rank_improve", "band_stale"])
    #expect(all.first(where: { $0.key == "band_unplayed" })?.title == "First Band Plays")
    #expect(all.first(where: { $0.key == "band_unplayed" })?.description == "Songs this band has not played yet.")
    #expect(all.first(where: { $0.key == "band_near_fc" })?.title == "Band FC Chase")
    #expect(all.first(where: { $0.key == "band_near_fc" })?.description == "Strong band runs that are close to a Full Combo.")
    #expect(all.first(where: { $0.key == "band_star_progress" })?.title == "Band Gold Star Push")
    #expect(all.first(where: { $0.key == "band_star_progress" })?.description == "Band scores with room to gain stars or turn gold.")
    #expect(all.first(where: { $0.key == "band_pct_push" })?.title == "Band Rank Push")
    #expect(all.first(where: { $0.key == "band_pct_push" })?.description == "Band scores close to the next percentile bracket.")
    #expect(all.first(where: { $0.key == "band_rank_improve" })?.title == "Biggest Band Rank Ups")
    #expect(all.first(where: { $0.key == "band_rank_improve" })?.description == "Lower-ranked band scores where a replay could move the team up.")
    #expect(all.first(where: { $0.key == "band_stale" })?.title == "Band Plays This Season")
    #expect(all.first(where: { $0.key == "band_stale" })?.description == "Band scores that have not been refreshed this season.")
    #expect(all.first(where: { $0.key == "band_pct_push" })?.songs.first(where: { $0.song.songId == "push" })?.percentileDisplay == "Top 5%")
    #expect(all.allSatisfy { $0.instrument == nil && $0.songs.allSatisfy { $0.instrument == nil } })
    #expect(all.first(where: { $0.key == "band_rank_improve" })?.songs.contains { $0.song.songId == "rank" } == true)
    #expect(all.first(where: { $0.key == "band_rank_improve" })?.songs.contains { $0.song.songId == "push" } == false)
    generator.resetForEndless()
    #expect(!generator.getNext(20).isEmpty)
}

@Test func bandModeLifecycleComboGateAndSoloRivalsAreIsolated() throws {
    let songs = try ["a", "b", "c", "d"].map { try fixtureSong($0) }
    let rival = RivalInfo(accountId: "r1", displayName: "Rival One", direction: "above", sharedSongCount: 4, aheadCount: 4, behindCount: 0)
    let matches = songs.map {
        RivalSongMatch(rival: rival, songId: $0.songId, instrument: .lead, userRank: 5, rivalRank: 2, rankDelta: -3, userScore: nil, rivalScore: nil)
    }
    let nonNilRivals = RivalDataIndex(
        songRivals: [rival],
        byRival: [rival.accountId: matches],
        closestRivalBySong: Dictionary(uniqueKeysWithValues: matches.map { (RivalDataIndex.closestKey($0.songId, .lead), $0) })
    )

    // Pre-initialization updateRivalDataInPlace with non-nil rivals in solo mode must not double-queue rivals.
    let soloGen = SuggestionGenerator(options: .init(seed: 1, disableSkipping: true, fixedDisplayCount: 2, currentSeason: 0))
    soloGen.setSource(songs: songs, scoresIndex: [:])
    soloGen.updateRivalDataInPlace(nonNilRivals)
    let soloAll = (0..<40).flatMap { _ in soloGen.getNext(10) }
    #expect(soloAll.contains { $0.key.hasPrefix("song_rival_") })
    #expect(Set(soloAll.map(\.key)).count == soloAll.count)

    // Band mode must ignore non-nil rival data both before and after initialization.
    let generator = SuggestionGenerator(options: .init(seed: 1, disableSkipping: true, fixedDisplayCount: 2, currentSeason: 0))
    generator.setSource(songs: songs, scoresIndex: [:])
    generator.updateRivalDataInPlace(nonNilRivals)
    generator.setBandSource(songs: songs, bandScores: [:], bandComboId: "combo")
    generator.updateRivalDataInPlace(nonNilRivals)
    generator.updateBandSourceInPlace(songs: songs, bandScores: [:], bandComboId: "combo")
    let bandBatch = generator.getNext(20)
    #expect(bandBatch.map(\.key) == ["band_unplayed_combo"])
    #expect(bandBatch.first?.title == "First Plays for This Combo")
    #expect(bandBatch.first?.description == "Songs this band has not played with the active combo yet.")
    #expect(bandBatch.allSatisfy { !$0.key.hasPrefix("song_rival_") })
    #expect(generator.getNext(20).isEmpty)
    generator.resetForEndless()
    #expect(generator.getNext(20).first?.title == "First Plays for This Combo")
    generator.setSource(songs: songs, scoresIndex: [:])
    #expect(generator.getNext(100).contains { !$0.key.hasPrefix("band_") })
}

@Test func bandPipelineThresholdVectorsPaginationAndSeasonZeroSuppression() throws {
    let songIds = [
        "unplayed",
        "near_fc_91", "near_fc_92", "near_fc_fc", "near_fc_4star",
        "stars_0", "stars_1", "stars_5", "stars_6",
        "pct_near", "pct_far", "pct_top1",
        "rank_10", "rank_14", "rank_no_total",
        "stale_s0", "stale_s1", "stale_s2",
    ]
    let songs = try songIds.map { try fixtureSong($0) }
    let rows = try [
        // stars: 6 + fc: false isolates band_near_fc from band_star_progress; accuracy 92% vs 91% tests exact threshold.
        bandScore("near_fc_91", accuracy: 91, stars: 6, fc: false, rank: 1, total: 100, percentile: 0.5, season: 2),
        bandScore("near_fc_92", accuracy: 92, stars: 6, fc: false, rank: 1, total: 100, percentile: 0.5, season: 2),
        bandScore("near_fc_fc", accuracy: 100, stars: 6, fc: true, rank: 1, total: 100, percentile: 0.5, season: 2),
        bandScore("near_fc_4star", accuracy: 95, stars: 4, fc: false, rank: 1, total: 100, percentile: 0.5, season: 2),
        bandScore("stars_0", accuracy: 50, stars: 0, fc: false, rank: 1, total: 100, percentile: 0.5, season: 2),
        bandScore("stars_1", accuracy: 50, stars: 1, fc: false, rank: 1, total: 100, percentile: 0.5, season: 2),
        bandScore("stars_5", accuracy: 85, stars: 5, fc: false, rank: 1, total: 100, percentile: 0.5, season: 2),
        bandScore("stars_6", accuracy: 85, stars: 6, fc: true, rank: 1, total: 100, percentile: 0.5, season: 2),
        bandScore("pct_near", accuracy: 50, stars: 6, fc: true, rank: 1, total: 100, percentile: 4.5, season: 2),
        bandScore("pct_far", accuracy: 50, stars: 6, fc: true, rank: 1, total: 100, percentile: 9.0, season: 2),
        bandScore("pct_top1", accuracy: 50, stars: 6, fc: true, rank: 1, total: 100, percentile: 0.5, season: 2),
        // percentile 14.0 (> 10% and outside Top 10% midpoint 12.5%) isolates band_rank_improve from band_pct_push.
        bandScore("rank_10", accuracy: 50, stars: 6, fc: true, rank: 10, total: 100, percentile: 10.0, season: 2),
        bandScore("rank_14", accuracy: 50, stars: 6, fc: true, rank: 14, total: 100, percentile: 14.0, season: 2),
        bandScore("rank_no_total", accuracy: 50, stars: 6, fc: true, rank: 50, total: 0, percentile: 50.0, season: 2),
        bandScore("stale_s0", accuracy: 50, stars: 6, fc: true, rank: 1, total: 100, percentile: 0.5, season: 0),
        bandScore("stale_s1", accuracy: 50, stars: 6, fc: true, rank: 1, total: 100, percentile: 0.5, season: 1),
        bandScore("stale_s2", accuracy: 50, stars: 6, fc: true, rank: 1, total: 100, percentile: 0.5, season: 2),
    ]
    let performances = Dictionary(uniqueKeysWithValues: rows.map { ($0.songId, $0) })

    // Verify multi-batch band pagination (3 + 3 = 6) and exact boundary inclusion/exclusion for all 6 band pipelines.
    let gen = SuggestionGenerator(options: .init(seed: 3, disableSkipping: true, fixedDisplayCount: 20, currentSeason: 2, mode: .band()))
    gen.setBandSource(songs: songs, bandScores: performances, bandComboId: nil)
    let page1 = gen.getNext(3)
    let page2 = gen.getNext(3)
    #expect(page1.count == 3)
    #expect(page2.count == 3)
    #expect(gen.getNext(3).isEmpty)
    let byKey = Dictionary(uniqueKeysWithValues: (page1 + page2).map { ($0.key, Set($0.songs.map(\.song.songId))) })

    #expect(byKey["band_unplayed"] == ["unplayed"])
    #expect(byKey["band_near_fc"]?.contains("near_fc_92") == true)
    #expect(byKey["band_near_fc"]?.contains("near_fc_91") == false)
    #expect(byKey["band_near_fc"]?.contains("near_fc_fc") == false)
    #expect(byKey["band_near_fc"]?.contains("near_fc_4star") == false)

    #expect(byKey["band_star_progress"]?.contains("stars_1") == true)
    #expect(byKey["band_star_progress"]?.contains("stars_5") == true)
    #expect(byKey["band_star_progress"]?.contains("stars_0") == false)
    #expect(byKey["band_star_progress"]?.contains("stars_6") == false)

    #expect(byKey["band_pct_push"]?.contains("pct_near") == true)
    #expect(byKey["band_pct_push"]?.contains("pct_far") == false)
    #expect(byKey["band_pct_push"]?.contains("pct_top1") == false)

    #expect(byKey["band_rank_improve"]?.contains("rank_14") == true)
    #expect(byKey["band_rank_improve"]?.contains("rank_10") == false)
    #expect(byKey["band_rank_improve"]?.contains("rank_no_total") == false)

    #expect(byKey["band_stale"]?.contains("stale_s1") == true)
    #expect(byKey["band_stale"]?.contains("stale_s0") == false)
    #expect(byKey["band_stale"]?.contains("stale_s2") == false)

    // Exact > 10% boundary check for band_rank_improve (10.1% included, 10.0% excluded).
    let rankBoundarySongs = try ["b10", "b10_1a", "b10_1b"].map { try fixtureSong($0) }
    let rankBoundaryRows = try [
        bandScore("b10", accuracy: 50, stars: 6, fc: true, rank: 10, total: 100, percentile: 10.0, season: 2),
        bandScore("b10_1a", accuracy: 50, stars: 6, fc: true, rank: 11, total: 100, percentile: 10.1, season: 2),
        bandScore("b10_1b", accuracy: 50, stars: 6, fc: true, rank: 11, total: 100, percentile: 10.1, season: 2),
    ]
    let rankGen = SuggestionGenerator(options: .init(seed: 1, disableSkipping: true, fixedDisplayCount: 1, currentSeason: 2, mode: .band()))
    rankGen.setBandSource(songs: rankBoundarySongs, bandScores: Dictionary(uniqueKeysWithValues: rankBoundaryRows.map { ($0.songId, $0) }), bandComboId: nil)
    let rankOnly = try #require(rankGen.getNext(10).first { $0.key == "band_rank_improve" })
    #expect(rankOnly.songs.allSatisfy { $0.song.songId != "b10" })
    #expect(rankOnly.songs.contains { $0.song.songId == "b10_1a" || $0.song.songId == "b10_1b" })

    // Season 0 must suppress band_stale completely.
    let s0 = SuggestionGenerator(options: .init(seed: 3, disableSkipping: true, fixedDisplayCount: 20, currentSeason: 0, mode: .band()))
    s0.setBandSource(songs: songs, bandScores: performances, bandComboId: nil)
    let s0Categories = s0.getNext(20)
    #expect(!s0Categories.contains { $0.key == "band_stale" })
    #expect(s0Categories.count == 5)
}

@Test func updateRivalDataInPlaceNilPurgesQueuedRivalPipelinesWithoutDuplicatingOnReEnable() throws {
    let songs = try (1...40).map { try fixtureSong("r\($0)") }
    let rival = RivalInfo(accountId: "r1", displayName: "Rival One", direction: "above", sharedSongCount: 40, aheadCount: 40, behindCount: 0)
    let matches = songs.map {
        RivalSongMatch(rival: rival, songId: $0.songId, instrument: .lead, userRank: 5, rivalRank: 2, rankDelta: -3, userScore: nil, rivalScore: nil)
    }
    let rivals = RivalDataIndex(
        songRivals: [rival],
        byRival: [rival.accountId: matches],
        closestRivalBySong: Dictionary(uniqueKeysWithValues: matches.map { (RivalDataIndex.closestKey($0.songId, .lead), $0) })
    )

    let gen = SuggestionGenerator(options: .init(seed: 11, disableSkipping: true, fixedDisplayCount: 2, currentSeason: 2))
    gen.setSource(songs: songs, scoresIndex: [:])
    gen.setRivalData(rivals)
    _ = gen.getNext(1) // initializes pipeline queue with rival closures
    let initialQueuedRivals = gen.queuedRivalPipelineCount
    #expect(initialQueuedRivals > 0)
    gen.updateRivalDataInPlace(nil)
    #expect(gen.queuedRivalPipelineCount == 0)
    let afterNil = (0..<60).flatMap { _ in gen.getNext(10) }
    #expect(afterNil.allSatisfy { !$0.key.hasPrefix("song_rival_") })

    // Re-enabling rivals after nil must emit rival categories once without duplicating queued closures.
    gen.resetForEndless()
    gen.setRivalData(rivals)
    _ = gen.getNext(1)
    gen.updateRivalDataInPlace(nil)
    #expect(gen.queuedRivalPipelineCount == 0)
    gen.updateRivalDataInPlace(rivals)
    let afterFirstReEnable = gen.queuedRivalPipelineCount
    #expect(afterFirstReEnable > 0)
    gen.updateRivalDataInPlace(rivals)
    #expect(gen.queuedRivalPipelineCount == afterFirstReEnable)
    let afterReEnable = (0..<60).flatMap { _ in gen.getNext(10) }
    let rivalKeys = afterReEnable.filter { $0.key.hasPrefix("song_rival_") }.map(\.key)
    #expect(!rivalKeys.isEmpty)
    #expect(Set(rivalKeys).count == rivalKeys.count)
}

// MARK: - Fixture builders
//
// The generator's anti-repetition state (`sessionShownSongs`) is shared across every
// pipeline within one generator instance: once ANY pipeline selects a song this session,
// every other pipeline treats it as "stale" and may skip rather than reuse it. Categories
// with overlapping predicates (e.g. `near_fc_any` and `unfc_<instrument>` both match a
// six-star, non-full-combo run) race for the same songs, and "unplayed"-shaped pipelines
// (`unplayed_<instrument>`, `first_plays_mixed`) sweep up *any* song missing a chart. Real
// catalogues have thousands of songs, so this is never visible; fixtures need either (a)
// fully "inert" filler scores on every non-target chart so unplayed-shaped pipelines never
// see the song, and/or (b) enough redundant qualifying songs that a same-shaped competitor
// claiming its `take` worth still leaves the target pipeline something fresh.

/// Build one catalogue row with a unique default title/artist (so two bare calls never
/// accidentally collide with the "same name" family). All nine charts are "supported"
/// (difficulty 0).
private func fixtureSong(_ id: String, _ title: String? = nil, _ artist: String? = nil, year: Int? = nil) throws -> Song {
    var record: [String: Any] = [
        "songId": id, "title": title ?? "Song \(id)", "artist": artist ?? "Artist \(id)",
        "difficulty": [
            "guitar": 0, "bass": 0, "drums": 0, "vocals": 0, "proGuitar": 0,
            "proBass": 0, "proVocals": 0, "proCymbals": 0, "proDrums": 0,
        ],
    ]
    if let year { record["year"] = year }
    return try JSONDecoder().decode(Song.self, from: JSONSerialization.data(withJSONObject: record))
}

/// The single-bit hex code `PlayerInstrumentCode` expects for a solo chart.
private func hexCode(_ instrument: Instrument) -> String {
    let index = Instrument.allCases.firstIndex(of: instrument)!
    return String(format: "%02x", 1 << index)
}

/// Build one compact-wire score record. `accuracy` is the desired *decoded* value
/// (0...1,000,000); the wire field is scaled down by 1000 to match `PlayerScore`'s decoder.
private func fixtureScore(
    _ songId: String, _ instrument: Instrument, stars: Int, accuracy: Double,
    fullCombo: Bool = false, rank: Int? = nil, totalEntries: Int? = nil, season: Int? = nil
) -> [String: Any] {
    var record: [String: Any] = [
        "si": songId, "ins": hexCode(instrument), "sc": 1_000_000, "st": stars,
        "fc": fullCombo, "acc": accuracy / 1_000,
    ]
    if let rank { record["rk"] = rank }
    if let totalEntries { record["te"] = totalEntries }
    if let season { record["sn"] = season }
    return record
}

/// A fully "inert" score: gold-starred, full combo, unranked, unseasoned. It never
/// matches any ported predicate, so pipelines that scan for unplayed/stale/percentile
/// signal ignore it entirely.
private func fillerScore(_ songId: String, _ instrument: Instrument) -> [String: Any] {
    fixtureScore(songId, instrument, stars: 6, accuracy: 1_000_000, fullCombo: true)
}

/// One song where `instrument` carries the given score and every other chart is filled
/// with `fillerScore`, so only the caller's intended pipelines can pick this song up.
///
/// Every `signalSong` shares one fixed artist ("Signal Artist"): the generator's ungated
/// `variety_pack` pipeline (no `shouldEmit` gate) greedily claims any two songs by
/// different artists, so leaving the artist to vary (as `fixtureSong`'s own per-id
/// default does) would let it silently steal fixture songs before the pipeline under
/// test gets a turn. A shared artist keeps `variety_pack` (needs 2+ distinct artists)
/// out of the running; titles stay unique so "same name" pipelines don't fire either.
private func signalSong(
    _ id: String, _ instrument: Instrument, stars: Int, accuracy: Double,
    fullCombo: Bool = false, rank: Int? = nil, totalEntries: Int? = nil, season: Int? = nil,
    year: Int? = nil
) throws -> (song: Song, records: [[String: Any]]) {
    let song = try fixtureSong(id, "Signal \(id)", "Signal Artist", year: year)
    var records = [
        fixtureScore(
            id, instrument, stars: stars, accuracy: accuracy, fullCombo: fullCombo,
            rank: rank, totalEntries: totalEntries, season: season
        ),
    ]
    for other in Instrument.allCases where other != instrument {
        records.append(fillerScore(id, other))
    }
    return (song, records)
}

/// Build `count` `signalSong`s on the same instrument with the same score shape, indexed
/// `prefix0`, `prefix1`, … This concentrates redundancy on one chart deliberately: spreading
/// candidates across several instruments would instead create several independent
/// single-instrument competitor pipelines (`unfc_<X>`, `stale_<X>_N`, …), each capable of
/// claiming its own song regardless of the others — which drains a small fixture faster,
/// not slower. A single shared instrument means there is only one such competitor, and it
/// can claim at most one page (`fixedDisplayCount`) per turn, so enough redundancy here
/// reliably survives it.
private func signalSongs(
    prefix: String, count: Int, instrument: Instrument, stars: Int, accuracy: Double,
    fullCombo: Bool = false, rankStart: Int = 2, totalEntries: Int? = nil, season: Int? = nil,
    year: Int? = nil
) throws -> (songs: [Song], records: [[String: Any]]) {
    let built = try (0..<count).map { offset in
        try signalSong(
            "\(prefix)\(offset)", instrument, stars: stars, accuracy: accuracy, fullCombo: fullCombo,
            rank: totalEntries != nil ? rankStart + offset : nil, totalEntries: totalEntries,
            season: season, year: year
        )
    }
    return (built.map(\.song), built.flatMap(\.records))
}

/// Flatten several `signalSong` results into one (songs, records) fixture.
private func combine(_ built: [(song: Song, records: [[String: Any]])]) -> (songs: [Song], records: [[String: Any]]) {
    (built.map(\.song), built.flatMap(\.records))
}

/// `signalSongs`-style fixture for `near_max_*`: `count` songs sharing one instrument,
/// each carrying a catalogue `maxScores` entry (CHOpt theoretical max) for that chart and
/// a fixed player `score` value on it. The target chart's other predicate fields (stars,
/// full combo, accuracy) are set "inert" (six-star full combo) — `near_max_*` is the only
/// ported family that reads raw score vs. CHOpt max rather than stars/accuracy/rank — and
/// every other chart is filled with `fillerScore`, exactly like `signalSongs`.
private func nearMaxSongs(
    prefix: String, count: Int, instrument: Instrument, score: Int, choptMax: Int, year: Int? = nil
) throws -> (songs: [Song], records: [[String: Any]]) {
    var songs: [Song] = []
    var records: [[String: Any]] = []
    for offset in 0..<count {
        let id = "\(prefix)\(offset)"
        var record: [String: Any] = [
            "songId": id, "title": "Signal \(id)", "artist": "Signal Artist",
            "difficulty": [
                "guitar": 0, "bass": 0, "drums": 0, "vocals": 0, "proGuitar": 0,
                "proBass": 0, "proVocals": 0, "proCymbals": 0, "proDrums": 0,
            ],
            "maxScores": [instrument.rawValue: choptMax],
        ]
        if let year { record["year"] = year }
        songs.append(try JSONDecoder().decode(Song.self, from: JSONSerialization.data(withJSONObject: record)))
        records.append(["si": id, "ins": hexCode(instrument), "sc": score, "st": 6, "fc": true, "acc": 1_000.0])
        for other in Instrument.allCases where other != instrument {
            records.append(fillerScore(id, other))
        }
    }
    return (songs, records)
}

/// Decode a batch of `fixtureScore` records into the session's `[songId: [Instrument: PlayerScore]]` shape.
private func scoreIndex(_ records: [[String: Any]]) throws -> [String: [Instrument: PlayerScore]] {
    guard !records.isEmpty else { return [:] }
    let data = try JSONSerialization.data(withJSONObject: records)
    let scores = try JSONDecoder().decode([PlayerScore].self, from: data)
    var index: [String: [Instrument: PlayerScore]] = [:]
    for score in scores { index[score.songId, default: [:]][score.instrument] = score }
    return index
}

/// One fresh, deterministic (non-skipping) generator over its own isolated fixture.
private func makeGenerator(
    songs: [Song], records: [[String: Any]] = [], currentSeason: Int = 0,
    fixedDisplayCount: Int = 2, seed: UInt32 = 7
) throws -> SuggestionGenerator {
    let generator = SuggestionGenerator(options: .init(
        seed: seed, disableSkipping: true, fixedDisplayCount: fixedDisplayCount, currentSeason: currentSeason
    ))
    generator.setSource(songs: songs, scoresIndex: try scoreIndex(records))
    return generator
}

/// Pull every category out of a small fixture in one page (small fixtures never need paging).
private func allCategories(_ generator: SuggestionGenerator) -> [SuggestionCategory] {
    generator.getNext(200)
}

// MARK: - RNG

@Test func seededRngIsDeterministicPerSeed() {
    var a = SeededSuggestionRng(seed: 42)
    var b = SeededSuggestionRng(seed: 42)
    var c = SeededSuggestionRng(seed: 43)
    let sequenceA = (0..<5).map { _ in a.nextDouble() }
    let sequenceB = (0..<5).map { _ in b.nextDouble() }
    let sequenceC = (0..<5).map { _ in c.nextDouble() }
    #expect(sequenceA == sequenceB)
    #expect(sequenceA != sequenceC)
    for value in sequenceA { #expect(value >= 0 && value < 1) }
}

@Test func seededRngNextIntStaysInRange() {
    var rng = SeededSuggestionRng(seed: 99)
    for _ in 0..<200 {
        let value = rng.nextInt(5)
        #expect((0..<5).contains(value))
    }
    #expect(rng.nextInt(0) == 0)
}

// MARK: - Near FC

@Test func nearFcAnyCollectsSixStarNonFullComboRunsAcrossInstruments() throws {
    // Single chart: its only competitor is `unfc_Solo_Guitar`, which can claim at most `take`.
    let fixture = try signalSongs(prefix: "nfa", count: 8, instrument: .lead, stars: 6, accuracy: 955_000)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let category = try #require(allCategories(generator).first { $0.key == "near_fc_any" })
    #expect(category.type == .nearFC)
    #expect(category.instrument == nil)
    #expect(category.songs.count == 2)
    #expect(category.songs.allSatisfy { $0.instrument != nil && $0.fullCombo == false })
}

@Test func nearFcRelaxedAcceptsFiveOrSixStarsAtNinetyTwoPercent() throws {
    // Six stars (not five) keeps this out of `almost_six_star` / `star_gains` / `more_stars`;
    // its only competitor is `unfc_<instrument>`, which can claim at most `take`.
    let fixture = try signalSongs(prefix: "nfr", count: 6, instrument: .bass, stars: 6, accuracy: 925_000)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let category = try #require(allCategories(generator).first { $0.key == "near_fc_relaxed" })
    #expect(category.songs.count == 2)
}

@Test(arguments: Instrument.allCases)
func unFcInstrumentIsScopedToOneChartWithNoPerSongInstrument(_ instrument: Instrument) throws {
    let built = try [
        signalSong("a", instrument, stars: 6, accuracy: 700_000),
        signalSong("b", instrument, stars: 6, accuracy: 750_000),
    ]
    let fixture = combine(built)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let key = "unfc_\(instrument.rawValue)"
    let category = try #require(allCategories(generator).first { $0.key == key })
    #expect(category.instrument == instrument)
    #expect(category.songs.count == 2)
    #expect(category.songs.allSatisfy { $0.instrument == nil })
}

@Test func sameNameNearFcGroupsDuplicateTitlesWithAQualifyingRun() throws {
    let a = try fixtureSong("a", "Echoes", "Artist One")
    let b = try fixtureSong("b", "Echoes", "Artist Two")
    let records = [
        fixtureScore("a", .proDrums, stars: 6, accuracy: 910_000),
        fixtureScore("b", .proDrums, stars: 1, accuracy: 400_000),
    ]
    let generator = try makeGenerator(songs: [a, b], records: records)
    let category = try #require(allCategories(generator).first { $0.key.hasPrefix("samename_nearfc_") })
    #expect(category.title.contains("Echoes"))
    #expect(category.type == .nearFC)
}

// MARK: - Star progress

@Test func almostSixStarsRequiresFiveStarsAtNinetyPercent() throws {
    // Five stars at 90%+ unavoidably also matches `star_gains` and `more_stars` (both
    // accept a five-star run); generous redundancy survives both claiming their `take`.
    let fixture = try signalSongs(prefix: "a6s", count: 8, instrument: .lead, stars: 5, accuracy: 905_000)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    #expect(allCategories(generator).contains { $0.key == "almost_six_star" })
}

@Test func starGainsAcceptsThreeToFiveStars() throws {
    // Three/four stars also matches `more_stars` (its only competitor here).
    let fixture = try signalSongs(prefix: "sg", count: 6, instrument: .lead, stars: 3, accuracy: 700_000)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    #expect(allCategories(generator).contains { $0.key == "star_gains" })
}

@Test func moreStarsAcceptsAnyPartialStarRun() throws {
    // One or two stars is isolated: too low for `star_gains` (needs 3+) or `almost_six_star`.
    let fixture = try signalSongs(prefix: "ms", count: 4, instrument: .lead, stars: 1, accuracy: 400_000)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    #expect(allCategories(generator).contains { $0.key == "more_stars" })
}

// MARK: - Unplayed

/// Totally unplayed songs sharing one artist (dodges `variety_pack`) so only the
/// unplayed-shaped pipelines (`unplayed_any`, `unplayed_<X>` for every X, `first_plays_mixed`,
/// `artist_unplayed_<artist>`) compete for them; each can claim only `take` per turn.
private func unplayedSongs(prefix: String, count: Int) throws -> [Song] {
    try (0..<count).map { try fixtureSong("\(prefix)\($0)", "Unplayed \(prefix)\($0)", "Unplayed Artist") }
}

@Test func unplayedAllOnlyIncludesSongsWithZeroScores() throws {
    let songs = try unplayedSongs(prefix: "u", count: 8)
    let generator = try makeGenerator(songs: songs)
    let category = try #require(allCategories(generator).first { $0.key == "unplayed_any" })
    #expect(category.type == .unplayed)
    #expect(category.songs.count == 2)
}

@Test(arguments: Instrument.allCases)
func unplayedInstrumentCoversEveryChart(_ instrument: Instrument) throws {
    // Every chart but `instrument` is filled with an inert score, so only
    // `unplayed_<instrument>` (and the always-eligible `first_plays_mixed`) see these songs.
    let built = try (0..<8).map { index -> (song: Song, records: [[String: Any]]) in
        let id = "u\(index)"
        let song = try fixtureSong(id, "Unplayed \(id)", "Unplayed Artist")
        let records = Instrument.allCases.filter { $0 != instrument }.map { fillerScore(id, $0) }
        return (song, records)
    }
    let fixture = combine(built)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let key = "unplayed_\(instrument.rawValue)"
    let category = try #require(allCategories(generator).first { $0.key == key })
    #expect(category.instrument == instrument)
}

@Test func firstPlaysMixedDrawsFromAnyUnplayedChart() throws {
    let songs = try unplayedSongs(prefix: "u", count: 4)
    let generator = try makeGenerator(songs: songs)
    let category = try #require(allCategories(generator).first { $0.key == "first_plays_mixed" })
    #expect(category.songs.allSatisfy { $0.instrument != nil })
}

// MARK: - Variety, artists, same name

@Test func varietyPackPicksDistinctArtists() throws {
    // Fully (inertly) scored so the ungated `first_plays_mixed` pipeline can't claim
    // these songs before `variety_pack` gets a turn.
    let ids = ["a", "b", "c"]
    let artists = ["Artist One", "Artist Two", "Artist Three"]
    let songs = try zip(ids, artists).map { id, artist in try fixtureSong(id, "Song \(id)", artist) }
    let records = ids.flatMap { id in Instrument.allCases.map { fillerScore(id, $0) } }
    let generator = try makeGenerator(songs: songs, records: records, fixedDisplayCount: 3)
    let category = try #require(allCategories(generator).first { $0.key == "variety_pack" })
    #expect(category.type == .varietyPack)
    let songArtists = Set(category.songs.map { $0.song.artist })
    #expect(songArtists.count == category.songs.count)
}

@Test func artistSamplerRotatingNeedsThreeSongsFromOneArtist() throws {
    let songs = try [
        fixtureSong("a", "One", "Prolific Artist"), fixtureSong("b", "Two", "Prolific Artist"),
        fixtureSong("c", "Three", "Prolific Artist"),
    ]
    let generator = try makeGenerator(songs: songs, fixedDisplayCount: 3)
    let category = try #require(allCategories(generator).first { $0.key.hasPrefix("artist_sampler_") })
    #expect(category.type == .artistEssentials)
    #expect(category.title.contains("Prolific Artist"))
}

@Test func artistFocusUnplayedGroupsUnplayedSongsByArtist() throws {
    let songs = try [fixtureSong("a", "One", "New Artist")]
    let generator = try makeGenerator(songs: songs, fixedDisplayCount: 1)
    let category = try #require(allCategories(generator).first { $0.key.hasPrefix("artist_unplayed_") })
    #expect(category.type == .artistDiscover)
    #expect(category.title == "Discover New Artist")
}

@Test func sameNameSetsGroupsDuplicateTitles() throws {
    let songs = try [fixtureSong("a", "Echoes", "Artist One"), fixtureSong("b", "Echoes", "Artist Two")]
    let generator = try makeGenerator(songs: songs)
    let category = try #require(allCategories(generator).first { $0.key.hasPrefix("samename_") && !$0.key.contains("nearfc") })
    #expect(category.type == .sameName)
    #expect(category.title.contains("Echoes"))
}

// MARK: - Almost elite / percentile push

@Test func almostEliteRequiresTopTwoToTopFivePercent() throws {
    // Bucket 2 (topPct in (1,2], i.e. rank 11...20 of 1000) unavoidably also matches
    // `pct_improve_2` and `pct_improve_<instrument>_2`; ten candidates outlast both.
    let fixture = try signalSongs(
        prefix: "ae", count: 10, instrument: .lead, stars: 4, accuracy: 800_000,
        rankStart: 11, totalEntries: 1_000
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let category = try #require(allCategories(generator).first { $0.key == "almost_elite" })
    #expect(category.type == .almostElite)
}

@Test(arguments: Instrument.allCases)
func almostEliteInstrumentIsScopedToOneChart(_ instrument: Instrument) throws {
    let fixture = try signalSongs(
        prefix: "aei", count: 18, instrument: instrument, stars: 4, accuracy: 800_000,
        rankStart: 11, totalEntries: 1_000
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let key = "almost_elite_\(instrument.rawValue)"
    let category = try #require(allCategories(generator).first { $0.key == key })
    #expect(category.instrument == instrument)
    #expect(category.songs.allSatisfy { $0.instrument == nil })
}

@Test func percentilePushFiresInTheLowerHalfOfABracket() throws {
    // Bucket 10 spans (5%, 10%]; near-next-bracket needs topPct <= 7.5, so rank 51...60
    // of 1000 (topPct 5.1...6.0) qualifies for both `pct_push` and `pct_improve_10`.
    let fixture = try signalSongs(
        prefix: "pp", count: 18, instrument: .lead, stars: 4, accuracy: 800_000,
        rankStart: 51, totalEntries: 1_000
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    #expect(allCategories(generator).contains { $0.key == "pct_push" })
}

@Test(arguments: Instrument.allCases)
func percentilePushInstrumentIsScopedToOneChart(_ instrument: Instrument) throws {
    let fixture = try signalSongs(
        prefix: "ppi", count: 10, instrument: instrument, stars: 4, accuracy: 800_000,
        rankStart: 51, totalEntries: 1_000
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let key = "pct_push_\(instrument.rawValue)"
    let category = try #require(allCategories(generator).first { $0.key == key })
    #expect(category.instrument == instrument)
}

// MARK: - Stale songs

@Test(arguments: [1, 2, 3, 4, 5])
func staleGlobalMatchesSeasonGap(_ minSeasonsAgo: Int) throws {
    // Concentrated on one instrument: `stale_<instrument>_<N>` is the only competitor,
    // and eight candidates outlast it claiming its own `take`.
    let currentSeason = 10
    let fixture = try signalSongs(
        prefix: "sg\(minSeasonsAgo)", count: 14, instrument: .lead, stars: 2, accuracy: 500_000,
        season: currentSeason - minSeasonsAgo
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records, currentSeason: currentSeason)
    let suffix = minSeasonsAgo >= 5 ? "5plus" : "\(minSeasonsAgo)"
    #expect(allCategories(generator).contains { $0.key == "stale_global_\(suffix)" })
}

@Test func staleGlobalRequiresAPositiveCurrentSeason() throws {
    let built = try [signalSong("a", .lead, stars: 2, accuracy: 500_000, season: 1)]
    let fixture = combine(built)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records, currentSeason: 0, fixedDisplayCount: 1)
    #expect(!allCategories(generator).contains { $0.key.hasPrefix("stale_") })
}

@Test(arguments: Instrument.allCases)
func staleInstrumentCoversEveryChart(_ instrument: Instrument) throws {
    // `stale_global_5plus` is the only competitor (same season gap, all instruments);
    // eight candidates outlast it claiming its own `take`.
    let fixture = try signalSongs(
        prefix: "si", count: 24, instrument: instrument, stars: 2, accuracy: 500_000, season: 1
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records, currentSeason: 6)
    let key = "stale_\(instrument.rawValue)_5plus"
    let category = try #require(allCategories(generator).first { $0.key == key })
    #expect(category.instrument == instrument)
    #expect(category.songs.allSatisfy { $0.instrument != nil })
}

// MARK: - Percentile improvement

/// Songs where `.lead` and `.bass` land in the same percentile bucket (needed for
/// `same_pct_improve` / `same_pct_<bucket>`), sharing one artist. `pct_improve_<bucket>`
/// and both `pct_improve_<lead/bass>_<bucket>` inevitably compete for the same songs
/// (by construction, every candidate here is also a valid entry for all three); enough
/// redundancy at a modest `take` survives all three claiming their share.
private func samePercentileBucketSongs(prefix: String, count: Int, rank: Int, totalEntries: Int) throws -> (songs: [Song], records: [[String: Any]]) {
    let built = try (0..<count).map { index -> (song: Song, records: [[String: Any]]) in
        let id = "\(prefix)\(index)"
        let song = try fixtureSong(id, "Signal \(id)", "Signal Artist")
        let records = [
            fixtureScore(id, .lead, stars: 2, accuracy: 600_000, rank: rank, totalEntries: totalEntries),
            fixtureScore(id, .bass, stars: 2, accuracy: 600_000, rank: rank, totalEntries: totalEntries),
        ] + Instrument.allCases.filter { $0 != .lead && $0 != .bass }.map { fillerScore(id, $0) }
        return (song, records)
    }
    return (built.map(\.song), built.flatMap(\.records))
}

@Test func samePercentileBucketNeedsTwoInstrumentsInOneNonEliteBucket() throws {
    // Bucket 10 (not 2...5) avoids competing directly with `almost_elite` too.
    let fixture = try samePercentileBucketSongs(prefix: "spb", count: 14, rank: 51, totalEntries: 1_000)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let category = try #require(allCategories(generator).first { $0.key == "same_pct_improve" })
    #expect(!category.songs.isEmpty)
    #expect(category.songs.allSatisfy { $0.percentileDisplay == "Top 10%" })
}

@Test func samePercentileBucketSpecificTargetsOneBucket() throws {
    let fixture = try samePercentileBucketSongs(prefix: "spbs", count: 24, rank: 51, totalEntries: 1_000)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let category = try #require(allCategories(generator).first { $0.key == "same_pct_10" })
    #expect(category.title == "Break Into Top 5%")
}

@Test func percentileImproveBucketMatchesAnyInstrumentAtThatBucket() throws {
    let fixture = try signalSongs(
        prefix: "pib", count: 10, instrument: .lead, stars: 2, accuracy: 600_000,
        rankStart: 51, totalEntries: 1_000
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    #expect(allCategories(generator).contains { $0.key == "pct_improve_10" })
}

@Test(arguments: Instrument.allCases)
func percentileImproveInstrumentIsScopedToOneChart(_ instrument: Instrument) throws {
    let fixture = try signalSongs(
        prefix: "pii", count: 10, instrument: instrument, stars: 2, accuracy: 600_000,
        rankStart: 51, totalEntries: 1_000
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let key = "pct_improve_\(instrument.rawValue)_10"
    let category = try #require(allCategories(generator).first { $0.key == key })
    #expect(category.instrument == instrument)
}

@Test(arguments: Instrument.allCases)
func improveInstrumentRankingsNeedsThreeDistinctBuckets(_ instrument: Instrument) throws {
    // Three buckets, several songs each: `pct_improve_<instrument>_<bucket>` competes
    // for every song in its own bucket, so each bucket needs more than one `take` worth.
    let buckets: [(rank: Int, total: Int)] = [(11, 1_000), (151, 1_000), (401, 1_000)] // buckets 2, 20, 50
    var songs: [Song] = []
    var records: [[String: Any]] = []
    for (bucketIndex, bucket) in buckets.enumerated() {
        for offset in 0..<28 {
            let id = "iir\(instrument.rawValue)_\(bucketIndex)_\(offset)"
            songs.append(try fixtureSong(id, "Signal \(id)", "Signal Artist"))
            records.append(fixtureScore(
                id, instrument, stars: 2, accuracy: 600_000,
                rank: bucket.rank + offset, totalEntries: bucket.total
            ))
            for other in Instrument.allCases where other != instrument {
                records.append(fillerScore(id, other))
            }
        }
    }
    let generator = try makeGenerator(songs: songs, records: records, fixedDisplayCount: 3)
    let key = "improve_rankings_\(instrument.rawValue)"
    let category = try #require(allCategories(generator).first { $0.key == key })
    #expect(category.songs.count == 3)
}

@Test func improveInstrumentRankingsNeedsAtLeastThreeBuckets() throws {
    let built = try [
        signalSong("a", .lead, stars: 2, accuracy: 600_000, rank: 2, totalEntries: 100),
        signalSong("b", .lead, stars: 2, accuracy: 600_000, rank: 20, totalEntries: 100),
    ]
    let fixture = combine(built)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    #expect(!allCategories(generator).contains { $0.key == "improve_rankings_Solo_Guitar" })
}

// MARK: - Decade variants

@Test func decadeVariantsRetitleAndStayWithinOneDecade() throws {
    // All 1980s candidates on one chart: only `unfc_Solo_Guitar` competes for them, and
    // twelve candidates outlast it claiming its own `take`. A single 1990s candidate
    // proves the decade split actually excludes other decades.
    let eighties = try signalSongs(
        prefix: "d85_", count: 24, instrument: .lead, stars: 6, accuracy: 955_000, year: 1985
    )
    let nineties = try signalSong("d95", .lead, stars: 6, accuracy: 960_000, year: 1995)
    let generator = try makeGenerator(
        songs: eighties.songs + [nineties.song], records: eighties.records + nineties.records
    )
    let categories = allCategories(generator)
    let decade = try #require(categories.first { $0.key == "near_fc_any_decade_80" })
    #expect(decade.title == "FC These Next! (80's)")
    #expect(decade.songs.count == 2)
    #expect(Set(decade.songs.map { $0.song.year }) == [1985])
}

@Test func unfcInstrumentDecadeVariantUsesInstrumentTitle() throws {
    // Several 1980s lead candidates so the non-decade `unfc_Solo_Guitar` pipeline
    // claiming its own `take` first still leaves the decade variant a same-decade pair.
    let fixture = try signalSongs(
        prefix: "ud85_", count: 24, instrument: .lead, stars: 6, accuracy: 700_000, year: 1985
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let category = try #require(allCategories(generator).first { $0.key == "unfc_Solo_Guitar_decade_80" })
    #expect(category.title == "Close Lead FCs (80's)")
    #expect(category.instrument == .lead)
}

@Test func unplayedAnyDecadeVariantUsesDecadeDescription() throws {
    // Extra redundancy: `unplayed_any` and `first_plays_mixed` both claim from this same
    // pool first, so the decade variant needs same-decade pairs left over afterwards.
    let songs = try (0..<24).map {
        try fixtureSong("u\($0)", "Unplayed u\($0)", "Unplayed Artist", year: 1985)
    }
    let generator = try makeGenerator(songs: songs)
    let category = try #require(allCategories(generator).first { $0.key == "unplayed_any_decade_80" })
    #expect(category.description == "Unplayed songs from the 80's.")
}

// MARK: - Session state across calls

@Test func getNextNeverRepeatsACategoryKeyWithinASession() throws {
    let songs = try [fixtureSong("a"), fixtureSong("b")]
    let generator = try makeGenerator(songs: songs)
    let first = generator.getNext(1)
    let rest = generator.getNext(200)
    #expect(Set(first.map(\.key)).isDisjoint(with: Set(rest.map(\.key))))
}

@Test func getNextEventuallyExhaustsThePipelineForAFixedSource() throws {
    let songs = try [fixtureSong("a"), fixtureSong("b")]
    let generator = try makeGenerator(songs: songs)
    _ = generator.getNext(1_000)
    #expect(generator.getNext(10).isEmpty)
}

@Test func resetForEndlessAllowsCategoriesToReappear() throws {
    let songs = try [fixtureSong("a"), fixtureSong("b")]
    let generator = try makeGenerator(songs: songs)
    let firstPass = generator.getNext(1_000)
    #expect(!firstPass.isEmpty)
    #expect(generator.getNext(10).isEmpty)

    generator.resetForEndless()
    let secondPass = generator.getNext(1_000)
    #expect(!secondPass.isEmpty)
    let overlap = Set(firstPass.map(\.key)).intersection(secondPass.map(\.key))
    #expect(!overlap.isEmpty)
}

@Test func emptySourceProducesNoCategories() {
    let generator = SuggestionGenerator(options: .init(disableSkipping: true))
    generator.setSource(songs: [], scoresIndex: [:])
    #expect(generator.getNext(50).isEmpty)
}

@Test func customRngInitializerIsUsable() throws {
    let songs = try [fixtureSong("a")]
    let generator = SuggestionGenerator(rng: SeededSuggestionRng(seed: 3), options: .init(disableSkipping: true))
    generator.setSource(songs: songs, scoresIndex: [:])
    #expect(!generator.getNext(50).isEmpty)
}

// MARK: - Remaining decade variant titles

@Test func moreStarsDecadeVariantSharesThePushToGoldTitle() throws {
    // One star: isolated from `star_gains` (needs 3+) and `almost_six_star` (needs exactly 5).
    let fixture = try signalSongs(
        prefix: "msd", count: 12, instrument: .lead, stars: 1, accuracy: 400_000, year: 1985
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let category = try #require(allCategories(generator).first { $0.key == "more_stars_decade_80" })
    #expect(category.title == "Push 80's to Gold")
}

@Test func starGainsDecadeVariantRetitlesForThatDecade() throws {
    let fixture = try signalSongs(
        prefix: "sgd", count: 12, instrument: .lead, stars: 3, accuracy: 700_000, year: 1985
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let category = try #require(allCategories(generator).first { $0.key == "star_gains_decade_80" })
    #expect(category.title == "Easy Star Gains (80's)")
}

@Test func firstPlaysMixedDecadeVariantStaysWithinOneDecade() throws {
    // Only `.lead` is unplayed (every other chart is inertly filled), so only
    // `unplayed_Solo_Guitar` and the ungated `first_plays_mixed`/`artist_sampler_*`
    // compete for these songs — not the whole "totally unplayed" pipeline army
    // (`unplayed_any` plus every other `unplayed_<X>`) that a zero-score fixture invites.
    let built = try (0..<20).map { index -> (song: Song, records: [[String: Any]]) in
        let id = "fpm\(index)"
        let song = try fixtureSong(id, "Signal \(id)", "Signal Artist", year: 1985)
        let records = Instrument.allCases.filter { $0 != .lead }.map { fillerScore(id, $0) }
        return (song, records)
    }
    let fixture = combine(built)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let category = try #require(allCategories(generator).first { $0.key == "first_plays_mixed_decade_80" })
    #expect(category.title == "First Plays (Mixed 80's)")
}

@Test func almostEliteDecadeVariantRetitlesForThatDecade() throws {
    let fixture = try signalSongs(
        prefix: "aed", count: 32, instrument: .lead, stars: 4, accuracy: 800_000,
        rankStart: 11, totalEntries: 1_000, year: 1985
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let category = try #require(allCategories(generator).first { $0.key == "almost_elite_decade_80" })
    #expect(category.title == "Almost Elite (80's)")
    #expect(category.description.contains("80's"))
}

@Test func almostEliteInstrumentDecadeVariantRetitlesForThatDecade() throws {
    let fixture = try signalSongs(
        prefix: "aeid", count: 20, instrument: .bass, stars: 4, accuracy: 800_000,
        rankStart: 11, totalEntries: 1_000, year: 1985
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let category = try #require(allCategories(generator).first { $0.key == "almost_elite_Solo_Bass_decade_80" })
    #expect(category.title == "Almost Elite on Bass (80's)")
    #expect(category.description.contains("Bass"))
}

@Test func percentilePushDecadeVariantRetitlesForThatDecade() throws {
    let fixture = try signalSongs(
        prefix: "ppd", count: 20, instrument: .lead, stars: 4, accuracy: 800_000,
        rankStart: 51, totalEntries: 1_000, year: 1985
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let category = try #require(allCategories(generator).first { $0.key == "pct_push_decade_80" })
    #expect(category.title == "Percentile Push (80's)")
}

@Test func percentilePushInstrumentDecadeVariantRetitlesForThatDecade() throws {
    let fixture = try signalSongs(
        prefix: "ppid", count: 20, instrument: .drums, stars: 4, accuracy: 800_000,
        rankStart: 51, totalEntries: 1_000, year: 1985
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let category = try #require(allCategories(generator).first { $0.key == "pct_push_Solo_Drums_decade_80" })
    #expect(category.title == "Percentile Push: Drums (80's)")
}

// MARK: - Probability gate and history-reset edge cases

/// A scripted RNG that always rolls "high" (never below any emit probability) so
/// `shouldEmit`'s ordinary probability roll always skips, exercising the skip-streak
/// force-emit path deterministically. `nextInt` is a fixed no-op shuffle.
private struct AlwaysSkipRng: SuggestionRng {
    mutating func nextDouble() -> Double { 0.999 }
    mutating func nextInt(_ maxExclusive: Int) -> Int { 0 }
}

@Test func shouldEmitForcesEmitAfterTwoConsecutiveSkips() throws {
    let fixture = try signalSongs(prefix: "fe", count: 2, instrument: .lead, stars: 6, accuracy: 700_000)
    let generator = SuggestionGenerator(
        rng: AlwaysSkipRng(), options: .init(disableSkipping: false, fixedDisplayCount: 2)
    )
    generator.setSource(songs: fixture.songs, scoresIndex: try scoreIndex(fixture.records))

    #expect(!generator.getNext(1_000).contains { $0.key == "unfc_Solo_Guitar" })
    generator.resetForEndless()
    #expect(!generator.getNext(1_000).contains { $0.key == "unfc_Solo_Guitar" })
    generator.resetForEndless()
    // A third consecutive turn forces the emit regardless of the (still unfavorable) roll.
    #expect(generator.getNext(1_000).contains { $0.key == "unfc_Solo_Guitar" })
}

@Test func selectNewFirstClearsExhaustedCategoryHistoryOnReuse() throws {
    let fixture = try signalSongs(prefix: "hx", count: 2, instrument: .lead, stars: 6, accuracy: 700_000)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records, fixedDisplayCount: 2)

    let first = generator.getNext(1_000).first { $0.key == "unfc_Solo_Guitar" }
    #expect(first?.songs.count == 2)

    generator.resetForEndless()
    // Both songs are already in `unfc_Solo_Guitar`'s own history; `selectNewFirst` clears
    // it rather than coming up empty a second time.
    let second = generator.getNext(1_000).first { $0.key == "unfc_Solo_Guitar" }
    #expect(second?.songs.count == 2)
}

// MARK: - Near max score

@Test func nearMaxFirstTierCollectsGapsWithinFiveThousand() throws {
    // 4,000 below the CHOpt max — inside the (0, 5k] tier. Eight candidates on one chart
    // so the catalogue-wide `variety_pack` pipeline (no `shouldEmit` gate on its own
    // eventual `selectNewFirst` call — see `signalSong`'s doc comment) can silently
    // mark at most one song "shown" without starving `near_max_5k`'s own fresh pool.
    let fixture = try nearMaxSongs(prefix: "nm5", count: 8, instrument: .lead, score: 96_000, choptMax: 100_000)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    let category = try #require(allCategories(generator).first { $0.key == "near_max_5k" })
    #expect(category.type == .nearMax)
    #expect(category.instrument == nil)
    #expect(category.title == "Almost Perfect (Within 5k)")
    #expect(category.description.contains("5,000"))
    #expect(category.songs.first?.instrument == .lead)
}

@Test func nearMaxTiersAreExclusiveGapRanges() throws {
    // Boundary gaps: 5,000 → 5k tier, 5,001 → 10k tier, 15,000 → 15k tier, and 15,001 →
    // no tier at all (beyond every ported gap range), ported from the web's three
    // exclusive `(minGap, maxGap]` calls to `nearMaxScore`. Eight candidates per tier for
    // the same `variety_pack` redundancy reason as the test above.
    let atFiveK = try nearMaxSongs(prefix: "b5_", count: 8, instrument: .lead, score: 95_000, choptMax: 100_000)
    let justOverFiveK = try nearMaxSongs(prefix: "b10_", count: 8, instrument: .bass, score: 94_999, choptMax: 100_000)
    let atFifteenK = try nearMaxSongs(prefix: "b15_", count: 8, instrument: .drums, score: 85_000, choptMax: 100_000)
    let overFifteenK = try nearMaxSongs(prefix: "b16_", count: 8, instrument: .vocals, score: 84_999, choptMax: 100_000)
    let generator = try makeGenerator(
        songs: atFiveK.songs + justOverFiveK.songs + atFifteenK.songs + overFifteenK.songs,
        records: atFiveK.records + justOverFiveK.records + atFifteenK.records + overFifteenK.records
    )
    let categories = allCategories(generator)
    let fiveK = try #require(categories.first { $0.key == "near_max_5k" })
    let tenK = try #require(categories.first { $0.key == "near_max_10k" })
    let fifteenK = try #require(categories.first { $0.key == "near_max_15k" })
    #expect(fiveK.songs.allSatisfy { $0.song.songId.hasPrefix("b5_") })
    #expect(tenK.songs.allSatisfy { $0.song.songId.hasPrefix("b10_") })
    #expect(fifteenK.songs.allSatisfy { $0.song.songId.hasPrefix("b15_") })
    #expect(!categories.contains { $0.songs.contains { $0.song.songId.hasPrefix("b16_") } })
}

@Test func nearMaxRequiresCatalogueMaxScores() throws {
    // No `maxScores` on the catalogue row at all: even an inert six-star score never
    // qualifies for any near-max tier.
    let fixture = try signalSong("nmx1", .lead, stars: 6, accuracy: 1_000_000, fullCombo: true)
    let generator = try makeGenerator(songs: [fixture.song], records: fixture.records)
    #expect(!allCategories(generator).contains { $0.key.hasPrefix("near_max_") })
}

@Test func nearMaxRequiresAPositivePlayerScore() throws {
    // A zero player score would otherwise land in the 5k tier (gap == choptMax == 3,000);
    // the ported predicate excludes it exactly like the web's `t.maxScore <= 0` guard.
    let fixture = try nearMaxSongs(prefix: "nz", count: 1, instrument: .lead, score: 0, choptMax: 3_000)
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    #expect(!allCategories(generator).contains { $0.key.hasPrefix("near_max_") })
}

@Test func nearMaxDecadeVariantRetitlesForThatDecade() throws {
    let eighties = try nearMaxSongs(
        prefix: "nmd8", count: 24, instrument: .lead, score: 96_000, choptMax: 100_000, year: 1985
    )
    let nineties = try nearMaxSongs(
        prefix: "nmd9", count: 1, instrument: .lead, score: 96_000, choptMax: 100_000, year: 1995
    )
    let generator = try makeGenerator(songs: eighties.songs + nineties.songs, records: eighties.records + nineties.records)
    let categories = allCategories(generator)
    let decade = try #require(categories.first { $0.key == "near_max_5k_decade_80" })
    #expect(decade.title == "Almost Perfect (Within 5k) (80's)")
    #expect(Set(decade.songs.map { $0.song.year }) == [1985])
}

/// Same seed + same source ⇒ identical category contents, the practical form of "PRNG
/// parity" verifiable from Swift alone (the web generator makes the same guarantee: a
/// fixed Mulberry32 seed reproduces a fixed shuffle order for a fixed source).
@Test func nearMaxScoreIsDeterministicForAFixedSeed() throws {
    let fixture = try nearMaxSongs(prefix: "nmseed", count: 12, instrument: .lead, score: 96_000, choptMax: 100_000)
    let first = try makeGenerator(
        songs: fixture.songs, records: fixture.records, fixedDisplayCount: 3, seed: 12_345
    )
    let second = try makeGenerator(
        songs: fixture.songs, records: fixture.records, fixedDisplayCount: 3, seed: 12_345
    )
    let firstCategory = try #require(allCategories(first).first { $0.key == "near_max_5k" })
    let secondCategory = try #require(allCategories(second).first { $0.key == "near_max_5k" })
    #expect(firstCategory.songs.map(\.song.songId) == secondCategory.songs.map(\.song.songId))
}

// MARK: - Rival fixture builders

/// One `RivalsAllSample` wire record (`{s, i, ur, rr, us, rs}`).
private func rivalSample(
    songIndex: Int, _ instrument: Instrument, userRank: Int, rivalRank: Int,
    userScore: Int? = nil, rivalScore: Int? = nil
) -> [String: Any] {
    var record: [String: Any] = ["s": songIndex, "i": instrument.rawValue, "ur": userRank, "rr": rivalRank]
    if let userScore { record["us"] = userScore }
    if let rivalScore { record["rs"] = rivalScore }
    return record
}

/// One `RivalsAllEntry` wire record (a rival inside a combo's `above`/`below` list).
private func rivalEntry(
    _ accountId: String, name: String? = nil, direction: String, shared: Int = 10,
    ahead: Int = 5, behind: Int = 5, rivalScore: Double = 100, samples: [[String: Any]] = []
) -> [String: Any] {
    var record: [String: Any] = [
        "accountId": accountId, "direction": direction, "sharedSongCount": shared,
        "aheadCount": ahead, "behindCount": behind, "rivalScore": rivalScore, "samples": samples,
    ]
    if let name { record["displayName"] = name }
    return record
}

/// Decode a `RivalsAllResponse` from hand-built combo dictionaries (`rivalEntry`/`rivalSample`).
private func rivalsAllFixture(
    accountId: String = "player1", songs: [String],
    combos: [(combo: String, above: [[String: Any]], below: [[String: Any]])]
) throws -> RivalsAllResponse {
    let dict: [String: Any] = [
        "accountId": accountId, "songs": songs,
        "combos": combos.map { ["combo": $0.combo, "above": $0.above, "below": $0.below] },
    ]
    return try JSONDecoder().decode(RivalsAllResponse.self, from: JSONSerialization.data(withJSONObject: dict))
}

// MARK: - Rival data index

@Test func rivalDataIndexKeepsTopFivePerDirectionInFirstSeenOrder() throws {
    let above = (0..<7).map { rivalEntry("above\($0)", direction: "above") }
    let response = try rivalsAllFixture(songs: ["s0"], combos: [(combo: "01", above: above, below: [])])
    let index = RivalDataIndex.build(from: response)
    #expect(index.songRivals.count == 5)
    #expect(index.songRivals.map(\.accountId) == (0..<5).map { "above\($0)" })
}

@Test func rivalDataIndexDedupsARivalAppearingInMultipleCombosAndMergesTheirMatches() throws {
    let comboOne = rivalEntry(
        "riv1", direction: "above", samples: [rivalSample(songIndex: 0, .lead, userRank: 5, rivalRank: 2)]
    )
    let comboTwo = rivalEntry(
        "riv1", direction: "above", samples: [rivalSample(songIndex: 1, .bass, userRank: 8, rivalRank: 1)]
    )
    let response = try rivalsAllFixture(
        songs: ["s0", "s1"],
        combos: [(combo: "01", above: [comboOne], below: []), (combo: "02", above: [comboTwo], below: [])]
    )
    let index = RivalDataIndex.build(from: response)
    #expect(index.songRivals.count == 1)
    #expect(index.byRival["riv1"]?.count == 2)
}

@Test func rivalDataIndexTracksTheClosestMatchPerSongAndChart() throws {
    let closeRival = rivalEntry(
        "close", direction: "above", samples: [rivalSample(songIndex: 0, .lead, userRank: 5, rivalRank: 4)]
    )
    let farRival = rivalEntry(
        "far", direction: "below", samples: [rivalSample(songIndex: 0, .lead, userRank: 5, rivalRank: 20)]
    )
    let response = try rivalsAllFixture(
        songs: ["s0"], combos: [(combo: "01", above: [closeRival], below: [farRival])]
    )
    let index = RivalDataIndex.build(from: response)
    let closest = try #require(index.closestRivalBySong[RivalDataIndex.closestKey("s0", .lead)])
    #expect(closest.rival.accountId == "close")
}

@Test func rivalDataIndexFiltersToOneComboWhenGiven() throws {
    let a = rivalEntry("a", direction: "above")
    let b = rivalEntry("b", direction: "above")
    let response = try rivalsAllFixture(
        songs: [], combos: [(combo: "01", above: [a], below: []), (combo: "03", above: [b], below: [])]
    )
    let filtered = RivalDataIndex.build(from: response, combo: "03")
    #expect(filtered.songRivals.map(\.accountId) == ["b"])
}

@Test func rivalDataIndexSkipsSamplesWithAnOutOfRangeSongIndex() throws {
    let rival = rivalEntry(
        "r", direction: "above", samples: [rivalSample(songIndex: 99, .lead, userRank: 1, rivalRank: 2)]
    )
    let response = try rivalsAllFixture(songs: ["s0"], combos: [(combo: "01", above: [rival], below: [])])
    let index = RivalDataIndex.build(from: response)
    #expect(index.byRival["r"]?.isEmpty == true)
    #expect(index.closestRivalBySong.isEmpty)
}

@Test func rivalDataIndexDefaultsAMissingDisplayNameToUnknown() throws {
    let rival = rivalEntry("anon", direction: "above")
    let response = try rivalsAllFixture(songs: [], combos: [(combo: "01", above: [rival], below: [])])
    let index = RivalDataIndex.build(from: response)
    #expect(index.songRivals.first?.displayName == "Unknown")
}

// MARK: - Rival suggestions
//
// `song_rival_gap`/`protect`/`battleground`/`slipping`/`dominate` build their own pool
// straight from `RivalDataIndex` matches — they don't need the catalogue score to satisfy
// any predicate — but they still run `shouldEmit`/`selectNewFirst` against the *shared*
// `sessionShownSongs` set like every other pipeline. A bare, all-zero-score fixture song is
// prime "unplayed" bait: `unplayed_any`/`unplayed_<instrument>`/`first_plays_mixed` (and,
// once any two candidates exist, `variety_pack`) will happily claim it first and zero out
// this pipeline's own `freshCount`, exactly the redundancy problem this file's very first
// comment describes. `inertRivalSong(s)` below is the fix: a fully "inert" six-star full
// combo on every chart, immune to every generic predicate (unplayed, near-FC, star
// progress, percentile, stale, near-max all require a state this never has), sharing one
// artist so `variety_pack` can never gather 2+ distinct artists from it either.

/// A single fully "inert" rival-test song (see block comment above).
private func inertRivalSong(_ id: String) throws -> (song: Song, records: [[String: Any]]) {
    try signalSong(id, .lead, stars: 6, accuracy: 1_000_000, fullCombo: true)
}

/// `count` fully "inert" rival-test songs, indexed `prefix0`, `prefix1`, ….
private func inertRivalSongs(prefix: String, count: Int) throws -> (songs: [Song], records: [[String: Any]]) {
    try signalSongs(prefix: prefix, count: count, instrument: .lead, stars: 6, accuracy: 1_000_000, fullCombo: true)
}

@Test func songRivalGapCollectsSongsWhereTheRivalBarelyLeads() throws {
    // Eight gap-qualifying (rankDelta < 0) candidates plus one excluded (rankDelta > 0,
    // belongs to "protect" instead); `artist_sampler_rotating` is the only pipeline that can
    // still claim any of them (up to `take`=2), so plenty stay fresh for this one's own turn.
    let gap = try inertRivalSongs(prefix: "rg", count: 8)
    let excluded = try inertRivalSong("rgx")
    let songs = gap.songs + [excluded.song]
    let records = gap.records + excluded.records

    var samples = (0..<8).map { rivalSample(songIndex: $0, .lead, userRank: 5, rivalRank: 6 + $0) } // delta -1...-8
    samples.append(rivalSample(songIndex: 8, .lead, userRank: 2, rivalRank: 1)) // delta +1: excluded
    let response = try rivalsAllFixture(
        songs: songs.map(\.songId),
        combos: [(combo: "01", above: [rivalEntry("riv", name: "Riv One", direction: "above", samples: samples)], below: [])]
    )
    let generator = try makeGenerator(songs: songs, records: records)
    generator.setRivalData(RivalDataIndex.build(from: response))
    let category = try #require(allCategories(generator).first { $0.key == "song_rival_gap_riv" })
    #expect(category.type == .songRivals)
    #expect(category.title == "Close the Gap vs Riv One")
    #expect(!category.songs.contains { $0.song.songId == "rgx" })
    #expect(category.songs.allSatisfy { $0.rivalName == "Riv One" && ($0.rivalRankDelta ?? 0) < 0 })
}

@Test func songRivalProtectCollectsSongsWhereThePlayerBarelyLeads() throws {
    let fixture = try inertRivalSongs(prefix: "rp", count: 8)
    let samples = (0..<8).map { rivalSample(songIndex: $0, .bass, userRank: 8 + $0, rivalRank: 5) } // delta +3...+10
    let response = try rivalsAllFixture(
        songs: fixture.songs.map(\.songId),
        combos: [(combo: "01", above: [rivalEntry("riv", name: "Riv Two", direction: "above", samples: samples)], below: [])]
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    generator.setRivalData(RivalDataIndex.build(from: response))
    let category = try #require(allCategories(generator).first { $0.key == "song_rival_protect_riv" })
    #expect(category.title == "Protect Your Lead vs Riv Two")
    #expect(category.songs.allSatisfy { ($0.rivalRankDelta ?? 0) > 0 })
}

@Test func songRivalBattlegroundNeedsTwoRivalsClusteredWithinTenRanks() throws {
    let fixture = try inertRivalSong("bg0")
    let rivalA = rivalEntry(
        "rA", direction: "above", samples: [rivalSample(songIndex: 0, .lead, userRank: 10, rivalRank: 12)]
    )
    let rivalB = rivalEntry(
        "rB", direction: "below", samples: [rivalSample(songIndex: 0, .lead, userRank: 10, rivalRank: 8)]
    )
    let response = try rivalsAllFixture(songs: ["bg0"], combos: [(combo: "01", above: [rivalA], below: [rivalB])])
    let generator = try makeGenerator(songs: [fixture.song], records: fixture.records)
    generator.setRivalData(RivalDataIndex.build(from: response))
    let category = try #require(allCategories(generator).first { $0.key == "song_rival_battleground" })
    #expect(category.songs.map(\.song.songId) == ["bg0"])
}

@Test func songRivalBattlegroundIgnoresASingleNearbyRival() throws {
    let fixture = try inertRivalSong("bg1")
    let rival = rivalEntry(
        "rOnly", direction: "above", samples: [rivalSample(songIndex: 0, .lead, userRank: 10, rivalRank: 12)]
    )
    let response = try rivalsAllFixture(songs: ["bg1"], combos: [(combo: "01", above: [rival], below: [])])
    let generator = try makeGenerator(songs: [fixture.song], records: fixture.records)
    generator.setRivalData(RivalDataIndex.build(from: response))
    #expect(!allCategories(generator).contains { $0.key == "song_rival_battleground" })
}

@Test func songRivalSpotlightNeedsThreeSharedSongsAndAlwaysEmitsOnce() throws {
    let songs = try (0..<3).map { try fixtureSong("sp\($0)") }
    let rival = rivalEntry(
        "riv", name: "Spotlight Rival", direction: "above",
        samples: [
            rivalSample(songIndex: 0, .lead, userRank: 10, rivalRank: 30), // behind
            rivalSample(songIndex: 1, .lead, userRank: 5, rivalRank: 1), // ahead
            rivalSample(songIndex: 2, .lead, userRank: 3, rivalRank: 2), // closest
        ]
    )
    let response = try rivalsAllFixture(
        songs: ["sp0", "sp1", "sp2"], combos: [(combo: "01", above: [rival], below: [])]
    )
    let generator = try makeGenerator(songs: songs, fixedDisplayCount: 3)
    generator.setRivalData(RivalDataIndex.build(from: response))
    let category = try #require(allCategories(generator).first { $0.key == "song_rival_spotlight_riv" })
    #expect(category.title == "Rival Spotlight: Spotlight Rival")
    #expect(category.songs.count == 3)
}

@Test func songRivalSpotlightNeedsAtLeastThreeMatches() throws {
    let songs = try (0..<2).map { try fixtureSong("sp2_\($0)") }
    let rival = rivalEntry(
        "riv", direction: "above",
        samples: [
            rivalSample(songIndex: 0, .lead, userRank: 10, rivalRank: 30),
            rivalSample(songIndex: 1, .lead, userRank: 5, rivalRank: 1),
        ]
    )
    let response = try rivalsAllFixture(songs: ["sp2_0", "sp2_1"], combos: [(combo: "01", above: [rival], below: [])])
    let generator = try makeGenerator(songs: songs)
    generator.setRivalData(RivalDataIndex.build(from: response))
    #expect(!allCategories(generator).contains { $0.key == "song_rival_spotlight_riv" })
}

@Test func songRivalSlippingNeedsALargeRivalLead() throws {
    // Eight candidates with a big rival lead (rankDelta < -20); same `artist_sampler_rotating`
    // margin reasoning as `songRivalGapCollectsSongsWhereTheRivalBarelyLeads`.
    let fixture = try inertRivalSongs(prefix: "sl", count: 8)
    let samples = (0..<8).map { rivalSample(songIndex: $0, .lead, userRank: 2, rivalRank: 30 + $0) } // delta -28...-35
    let response = try rivalsAllFixture(
        songs: fixture.songs.map(\.songId),
        combos: [(combo: "01", above: [rivalEntry("riv", name: "Slip Rival", direction: "above", samples: samples)], below: [])]
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    generator.setRivalData(RivalDataIndex.build(from: response))
    let category = try #require(allCategories(generator).first { $0.key == "song_rival_slipping_riv" })
    #expect(category.title == "Slip Rival is Pulling Ahead")
}

@Test func songRivalDominateNeedsALargePlayerLead() throws {
    let fixture = try inertRivalSongs(prefix: "dm", count: 8)
    let samples = (0..<8).map { rivalSample(songIndex: $0, .lead, userRank: 50 + $0, rivalRank: 5) } // delta +45...+52
    let response = try rivalsAllFixture(
        songs: fixture.songs.map(\.songId),
        combos: [(combo: "01", above: [], below: [rivalEntry("riv", name: "Underdog", direction: "below", samples: samples)])]
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    generator.setRivalData(RivalDataIndex.build(from: response))
    let category = try #require(allCategories(generator).first { $0.key == "song_rival_dominate_riv" })
    #expect(category.title == "Dominate Underdog")
}

@Test func songRivalNearFcAnnotatesNearFcRunsWithASharedRival() throws {
    // Eight near-FC candidates: `near_fc_relaxed` and `unfc_Solo_Guitar` also match this
    // shape and can each claim up to `take`=2, so eight comfortably outlasts both.
    let fixture = try signalSongs(prefix: "nfx", count: 8, instrument: .lead, stars: 6, accuracy: 930_000)
    let samples = (0..<8).map { rivalSample(songIndex: $0, .lead, userRank: 5, rivalRank: 2) }
    let response = try rivalsAllFixture(
        songs: fixture.songs.map(\.songId),
        combos: [(combo: "01", above: [rivalEntry("riv", name: "FC Rival", direction: "above", samples: samples)], below: [])]
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    generator.setRivalData(RivalDataIndex.build(from: response))
    let category = try #require(allCategories(generator).first { $0.key == "song_rival_near_fc" })
    #expect(category.type == .songRivals)
    #expect(category.title == "FC These to Beat FC Rival!")
    #expect(category.songs.allSatisfy { $0.rivalName == "FC Rival" })
}

@Test func songRivalStaleRequiresARivalLeadOnAStaleSeasonScore() throws {
    // Twenty-four candidates: a season gap of 5 matches *every* `stale_global_<N>` and
    // `stale_Solo_Guitar_<N>` bucket (N=1...5, since each uses "gap >= N"), so up to ten
    // generic competitors can each claim `take`=2 — the same redundancy budget as the
    // existing `staleInstrumentCoversEveryChart` test.
    let fixture = try signalSongs(prefix: "stx", count: 24, instrument: .lead, stars: 2, accuracy: 500_000, season: 1)
    let samples = (0..<24).map { rivalSample(songIndex: $0, .lead, userRank: 2, rivalRank: 20) } // delta -18
    let response = try rivalsAllFixture(
        songs: fixture.songs.map(\.songId),
        combos: [(combo: "01", above: [rivalEntry("riv", name: "Stale Rival", direction: "above", samples: samples)], below: [])]
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records, currentSeason: 6)
    generator.setRivalData(RivalDataIndex.build(from: response))
    let category = try #require(allCategories(generator).first { $0.key == "song_rival_stale" })
    #expect(category.title == "Stale Songs Your Rivals Are Beating You On")
    #expect(category.songs.allSatisfy { ($0.rivalRankDelta ?? 0) == -18 })
}

@Test func songRivalStaleRequiresAPositiveCurrentSeason() throws {
    let fixture = try signalSong("stz", .lead, stars: 2, accuracy: 500_000, season: 1)
    let response = try rivalsAllFixture(
        songs: ["stz"],
        combos: [(
            combo: "01",
            above: [rivalEntry(
                "riv", direction: "above",
                samples: [rivalSample(songIndex: 0, .lead, userRank: 20, rivalRank: 2)]
            )],
            below: []
        )]
    )
    let generator = try makeGenerator(songs: [fixture.song], records: fixture.records, currentSeason: 0)
    generator.setRivalData(RivalDataIndex.build(from: response))
    #expect(!allCategories(generator).contains { $0.key == "song_rival_stale" })
}

@Test func songRivalStarGainsRequiresARivalLeadOnAPartialStarRun() throws {
    // Eight candidates: the generic `star_gains` and `more_stars` families also match a
    // four-star run and can each claim up to `take`=2.
    let fixture = try signalSongs(prefix: "sgx", count: 8, instrument: .lead, stars: 4, accuracy: 700_000)
    let samples = (0..<8).map { rivalSample(songIndex: $0, .lead, userRank: 2, rivalRank: 10) } // delta -8
    let response = try rivalsAllFixture(
        songs: fixture.songs.map(\.songId),
        combos: [(combo: "01", above: [rivalEntry("riv", name: "Star Rival", direction: "above", samples: samples)], below: [])]
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    generator.setRivalData(RivalDataIndex.build(from: response))
    let category = try #require(allCategories(generator).first { $0.key == "song_rival_star_gains" })
    #expect(category.title == "Gain Stars & Beat Star Rival")
}

@Test func songRivalPctPushRequiresARivalLeadOutsideTopOnePercent() throws {
    // Thirty bucket-10 candidates: the generic `percentilePush`, `pct_improve_10`,
    // `pct_improve_Solo_Guitar_10` and `artist_sampler_rotating` families all match this
    // same-artist shape too, each claiming up to `take`=2.
    let fixture = try signalSongs(
        prefix: "ppx", count: 30, instrument: .lead, stars: 4, accuracy: 800_000, rankStart: 51, totalEntries: 1_000
    )
    let samples = (0..<30).map { rivalSample(songIndex: $0, .lead, userRank: 10, rivalRank: 51) } // delta -41
    let response = try rivalsAllFixture(
        songs: fixture.songs.map(\.songId),
        combos: [(combo: "01", above: [rivalEntry("riv", name: "Push Rival", direction: "above", samples: samples)], below: [])]
    )
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)
    generator.setRivalData(RivalDataIndex.build(from: response))
    let category = try #require(allCategories(generator).first { $0.key == "song_rival_pct_push" })
    #expect(category.title == "Climb Past Push Rival")
}

// MARK: - Named-rival cross-pollination cards list only that rival (#656)

/// Two rivals, each the only (so the closest) rival on alternating Lead songs: "Alpha Rival"
/// on even indexes, "Beta Rival" on odd ones.
private func twoRivalResponse(songIds: [String], userRank: Int, rivalRank: Int) throws -> RivalsAllResponse {
    func samples(_ parity: Int) -> [[String: Any]] {
        songIds.indices.filter { $0 % 2 == parity }.map {
            rivalSample(songIndex: $0, .lead, userRank: userRank, rivalRank: rivalRank)
        }
    }
    return try rivalsAllFixture(
        songs: songIds,
        combos: [(
            combo: "01",
            above: [
                rivalEntry("riv-a", name: "Alpha Rival", direction: "above", samples: samples(0)),
                rivalEntry("riv-b", name: "Beta Rival", direction: "above", samples: samples(1)),
            ],
            below: []
        )]
    )
}

/// Across many seeds, a named-rival card lists only the rival its title names, every row is
/// annotated with that rival, and the named rival varies with the shuffle.
private func expectNamedRivalOnly(
    key: String, title: (String) -> String, songs: [Song], records: [[String: Any]], response: RivalsAllResponse
) throws {
    var headlines = Set<String>()
    var largestCard = 0
    for seed in UInt32(1)...24 {
        let generator = try makeGenerator(songs: songs, records: records, fixedDisplayCount: 4, seed: seed)
        generator.setRivalData(RivalDataIndex.build(from: response))
        guard let category = allCategories(generator).first(where: { $0.key == key }) else { continue }
        let names = Set(category.songs.map { $0.rivalName ?? "<none>" })
        #expect(names.count == 1, "seed \(seed): \(category.title) lists \(names.sorted())")
        let accounts = Set(category.songs.map { $0.rivalAccountId ?? "<none>" })
        #expect(accounts.count == 1, "seed \(seed): \(accounts.sorted())")
        guard let name = names.first else { continue }
        #expect(category.title == title(name), "seed \(seed): \(category.title)")
        headlines.insert(name)
        largestCard = max(largestCard, category.songs.count)
    }
    #expect(largestCard >= 2, "at least one card had several rows to compare")
    #expect(headlines == ["Alpha Rival", "Beta Rival"], "the named rival comes from the shuffle: \(headlines)")
}

@Test func climbPastListsOnlyTheNamedRival() throws {
    let fixture = try signalSongs(
        prefix: "cpx", count: 30, instrument: .lead, stars: 4, accuracy: 800_000, rankStart: 51, totalEntries: 1_000
    )
    let response = try twoRivalResponse(songIds: fixture.songs.map(\.songId), userRank: 10, rivalRank: 51)
    try expectNamedRivalOnly(
        key: "song_rival_pct_push", title: { "Climb Past \($0)" },
        songs: fixture.songs, records: fixture.records, response: response
    )
}

@Test func gainStarsAndBeatListsOnlyTheNamedRival() throws {
    let fixture = try signalSongs(prefix: "gsx", count: 16, instrument: .lead, stars: 4, accuracy: 700_000)
    let response = try twoRivalResponse(songIds: fixture.songs.map(\.songId), userRank: 2, rivalRank: 10)
    try expectNamedRivalOnly(
        key: "song_rival_star_gains", title: { "Gain Stars & Beat \($0)" },
        songs: fixture.songs, records: fixture.records, response: response
    )
}

@Test func fcTheseToBeatListsOnlyTheNamedRival() throws {
    let fixture = try signalSongs(prefix: "fcx", count: 16, instrument: .lead, stars: 6, accuracy: 930_000)
    let response = try twoRivalResponse(songIds: fixture.songs.map(\.songId), userRank: 5, rivalRank: 2)
    try expectNamedRivalOnly(
        key: "song_rival_near_fc", title: { "FC These to Beat \($0)!" },
        songs: fixture.songs, records: fixture.records, response: response
    )
}

/// A named rival with a single candidate song gets a one-row card; it never borrows another
/// rival's songs to fill the card.
@Test func namedRivalCardNeverBorrowsAnotherRivalsSongs() throws {
    // Alpha leads on one song, Beta on fifteen: whichever is named, every row is theirs.
    let fixture = try signalSongs(
        prefix: "cpy", count: 16, instrument: .lead, stars: 4, accuracy: 800_000, rankStart: 51, totalEntries: 1_000
    )
    let ids = fixture.songs.map(\.songId)
    let response = try rivalsAllFixture(
        songs: ids,
        combos: [(
            combo: "01",
            above: [
                rivalEntry("riv-a", name: "Alpha Rival", direction: "above",
                           samples: [rivalSample(songIndex: 0, .lead, userRank: 10, rivalRank: 51)]),
                rivalEntry("riv-b", name: "Beta Rival", direction: "above",
                           samples: (1..<16).map { rivalSample(songIndex: $0, .lead, userRank: 10, rivalRank: 51) }),
            ],
            below: []
        )]
    )
    for seed in UInt32(1)...12 {
        let generator = try makeGenerator(songs: fixture.songs, records: fixture.records, fixedDisplayCount: 4, seed: seed)
        generator.setRivalData(RivalDataIndex.build(from: response))
        guard let category = allCategories(generator).first(where: { $0.key == "song_rival_pct_push" }) else { continue }
        let expected = category.title == "Climb Past Alpha Rival" ? ["cpy0"] : nil
        if let expected { #expect(category.songs.map(\.song.songId) == expected, "seed \(seed)") }
        #expect(category.songs.allSatisfy { "Climb Past \($0.rivalName ?? "")" == category.title }, "seed \(seed)")
    }
}

@Test func noRivalCategoriesEmitWithoutRivalData() throws {
    let songs = try [fixtureSong("nr0")]
    let generator = try makeGenerator(songs: songs)
    #expect(!allCategories(generator).contains { $0.key.hasPrefix("song_rival_") })
}

@Test func settingRivalDataAfterInitializationSplicesRivalPipelinesToTheFront() throws {
    // Three inert candidates, not one: the ungated `variety_pack` pipeline calls its own
    // `selectNewFirst` (marking a song "shown") *before* its final `display.count >= 2`
    // check, so even a same-artist fixture that blocks it from ever completing still loses
    // exactly one candidate to that failed attempt during the drain below (a pre-existing
    // generator quirk ported from the web, not specific to rival pipelines — see this file's
    // very first comment). One spare candidate is enough to survive it.
    let fixture = try inertRivalSongs(prefix: "li", count: 3)
    let rival = rivalEntry(
        "riv", name: "Late Rival", direction: "above",
        samples: (0..<3).map { rivalSample(songIndex: $0, .lead, userRank: 5, rivalRank: 8) } // delta -3
    )
    let response = try rivalsAllFixture(songs: fixture.songs.map(\.songId), combos: [(combo: "01", above: [rival], below: [])])
    let generator = try makeGenerator(songs: fixture.songs, records: fixture.records)

    // Drain the (rival-free) pipeline queue first, matching a slow `/rivals/all` fetch
    // resolving after the first page has already rendered.
    _ = generator.getNext(200)

    generator.setRivalData(RivalDataIndex.build(from: response))
    let category = try #require(generator.getNext(200).first { $0.key == "song_rival_gap_riv" })
    #expect(fixture.songs.map(\.songId).contains(category.songs.first?.song.songId ?? ""))
}

/// Same seed + same source + same rival data ⇒ identical category contents, the same
/// practical determinism bar as `nearMaxScoreIsDeterministicForAFixedSeed`.
@Test func songRivalGapIsDeterministicForAFixedSeed() throws {
    let fixture = try inertRivalSongs(prefix: "rgd", count: 6)
    let samples = (0..<6).map { rivalSample(songIndex: $0, .lead, userRank: 5, rivalRank: 6 + $0) }
    let response = try rivalsAllFixture(
        songs: fixture.songs.map(\.songId),
        combos: [(combo: "01", above: [rivalEntry("riv", name: "Seed Rival", direction: "above", samples: samples)], below: [])]
    )
    let first = try makeGenerator(songs: fixture.songs, records: fixture.records, fixedDisplayCount: 3, seed: 999)
    first.setRivalData(RivalDataIndex.build(from: response))
    let second = try makeGenerator(songs: fixture.songs, records: fixture.records, fixedDisplayCount: 3, seed: 999)
    second.setRivalData(RivalDataIndex.build(from: response))
    let firstCategory = try #require(allCategories(first).first { $0.key == "song_rival_gap_riv" })
    let secondCategory = try #require(allCategories(second).first { $0.key == "song_rival_gap_riv" })
    #expect(firstCategory.songs.map(\.song.songId) == secondCategory.songs.map(\.song.songId))
}

// MARK: - Season fallback

@Test func suggestionSeasonFallsBackToHighestPlayerScoreSeason() throws {
    let scores = try scoreIndex([
        fixtureScore("a", .lead, stars: 1, accuracy: 500_000, season: 3),
        fixtureScore("a", .bass, stars: 1, accuracy: 500_000, season: 7),
    ])
    #expect(SuggestionSeason.effective(currentSeason: nil, scores: scores) == 7)
    #expect(SuggestionSeason.effective(currentSeason: 0, scores: scores) == 7)
    #expect(SuggestionSeason.effective(currentSeason: 9, scores: scores) == 9)
    #expect(SuggestionSeason.effective(currentSeason: nil, scores: [:]) == 0)
}



