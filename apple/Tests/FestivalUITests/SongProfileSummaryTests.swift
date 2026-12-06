import Foundation
import SwiftUI
import Testing
@testable import FestivalCore
@testable import FestivalUI

private struct SummaryFixtureProfiles: Decodable {
    let profiles: [String: PlayerProfileResponse]
}

/// Load the same original profile bytes served by the device fixture.
///
/// - Returns: Two individually validated synthetic player envelopes.
/// - Throws: A missing fixture or invalid compact score row.
func selectedFixtureProfiles() throws -> [String: PlayerProfileResponse] {
    let fixtureURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("contracts/fixtures/player-demo.json")
    let fixtures = try JSONDecoder().decode(
        SummaryFixtureProfiles.self, from: Data(contentsOf: fixtureURL)
    )
    for (accountId, profile) in fixtures.profiles {
        #expect(try profile.validate(requestedAccountId: accountId) == .available)
    }
    return fixtures.profiles
}

/// Use the same validated synthetic song and season as source/browser captures.
///
/// - Returns: Charted Pulse and its current catalogue season.
/// - Throws: Inconsistent catalogue bytes or a missing fixture song.
private func selectedFixtureSong() throws -> (song: Song, season: Int) {
    let fixtureURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("contracts/fixtures/songs-demo.json")
    let catalogue = try JSONDecoder().decode(
        SongsResponse.self, from: Data(contentsOf: fixtureURL)
    )
    try catalogue.validate()
    return (
        try #require(catalogue.songs.first { $0.songId == "fixture-pulse" }),
        try #require(catalogue.currentSeason)
    )
}

/// A selected FC song is projected into seven source-ordered, independent fields.
@Test func selectedSongMetadataProjectsSourceOrderAndCurrentSeason() throws {
    let player = try #require(selectedFixtureProfiles()["fixture-player-2"])
    let score = try #require(player.scoreIndex(
        requestedAccountId: "fixture-player-2"
    )["fixture-pulse"]?[.lead])
    let context = try selectedFixtureSong()
    let fields = try SongProfileCardPolicy.fields(
        for: score, chart: .lead, song: context.song,
        currentSeason: context.season, visibility: SongMetadataVisibility()
    )
    #expect(fields.map(\.id) == [
        .score, .accuracy, .percentile, .stars,
        .season, .intensity, .difficulty
    ])
    #expect(fields[0] == .score(99_800))
    #expect(fields[1] == .accuracy(979_000, fullCombo: true,
                                  percentageVisible: true, tint: nil))
    #expect(fields[1].announcement == "Full combo, accuracy 97.9 percent")
    #expect(fields[2] == .percentile("Top 10%", tier: .ordinary))
    #expect(fields[3] == .stars(count: 5, gold: false))
    #expect(fields[4] == .season(9, current: true))
    #expect(fields[5] == .intensity(2))
    #expect(fields[5].announcement == "Song intensity 3 of 7")
    #expect(SongMetadataField.intensity(1e200).announcement == "Song intensity 7 of 7")
    #expect(fields[6] == .difficulty(3))
    #expect(fields[6].announcement == "Expert difficulty")
}

/// Settings' saved Song row order (`fst.settings.songRowVisualOrder`) reorders an
/// already-computed field list without adding, dropping or renaming any field.
@Test func reorderedAppliesTheSavedSongRowFieldOrder() throws {
    let player = try #require(selectedFixtureProfiles()["fixture-player-2"])
    let score = try #require(player.scoreIndex(
        requestedAccountId: "fixture-player-2"
    )["fixture-pulse"]?[.lead])
    let context = try selectedFixtureSong()
    let fields = try SongProfileCardPolicy.fields(
        for: score, chart: .lead, song: context.song,
        currentSeason: context.season, visibility: SongMetadataVisibility()
    )
    // Put Stars first, Score last; leave the rest in their saved relative order.
    let order: [MetadataField] = [
        .stars, .percentage, .percentile, .season, .intensity, .difficulty, .lastPlayed, .score,
    ]
    let reordered = SongProfileCardPolicy.reordered(fields, by: order)
    #expect(reordered.map(\.id) == [
        .stars, .accuracy, .percentile, .season, .intensity, .difficulty, .score,
    ])
    #expect(Set(reordered.map(\.id)) == Set(fields.map(\.id)), "reordering never drops a field")

    // A field kind absent from a stale saved order keeps its source position.
    let partial = SongProfileCardPolicy.reordered(fields, by: [.stars])
    #expect(partial.first?.id == .stars)
    #expect(partial.count == fields.count)
}

/// The next *available* field becomes primary without weakening FC visibility.
@Test func hiddenScorePromotesAccuracyAndHiddenPercentageRetainsFullCombo() throws {
    let profile = try #require(selectedFixtureProfiles()["fixture-player-2"])
    let lead = try #require(profile.scoreIndex(
        requestedAccountId: "fixture-player-2"
    )["fixture-pulse"]?[.lead])
    let context = try selectedFixtureSong()
    var visible = SongMetadataVisibility()
    visible.score = false
    var fields = try SongProfileCardPolicy.fields(
        for: lead, chart: .lead, song: context.song,
        currentSeason: context.season, visibility: visible
    )
    #expect(fields.first?.id == .accuracy)
    #expect(fields.first?.announcement == "Full combo, accuracy 97.9 percent")
    visible.percentage = false
    fields = try SongProfileCardPolicy.fields(
        for: lead, chart: .lead, song: context.song,
        currentSeason: context.season, visibility: visible
    )
    #expect(fields.first == .accuracy(nil, fullCombo: true,
                                      percentageVisible: false, tint: nil))
    #expect(fields.first?.announcement == "Full combo")
    visible.percentile = false
    visible.stars = false
    visible.season = false
    visible.intensity = false
    visible.difficulty = false
    visible.lastPlayed = false
    #expect(try SongProfileCardPolicy.fields(
        for: lead, chart: .lead, song: context.song,
        currentSeason: context.season, visibility: visible
    ).map(\.id) == [.accuracy])
}

/// Rank tiers, six gold stars, old seasons and missing FC accuracy cannot invent values.
@Test func profileMetadataEdgeTiersAndMissingAccuracyStayExplicit() throws {
    let context = try selectedFixtureSong()
    let edge = try JSONDecoder().decode(PlayerProfileResponse.self, from: Data("""
    {"accountId":"fixture-edge","totalScores":1,"scores":[{
      "si":"fixture-pulse","ins":"01","sc":1234567,"fc":true,
      "st":6,"dif":0,"sn":8,"rk":1,"te":1000000,
      "vlp":"2026-09-20T12:34:56.1234567Z"}]}
    """.utf8))
    _ = try edge.validate(requestedAccountId: "fixture-edge")
    let row = try #require(edge.scores.first)
    let fields = try SongProfileCardPolicy.fields(
        for: row, chart: .lead, song: context.song,
        currentSeason: context.season, visibility: SongMetadataVisibility()
    )
    #expect(fields.map(\.id) == [
        .score, .accuracy, .percentile, .stars, .season,
        .intensity, .difficulty
    ])
    #expect(fields[0] == .score(1_234_567))
    #expect(fields[1] == .accuracy(nil, fullCombo: true,
                                  percentageVisible: true, tint: nil))
    #expect(fields[1].announcement == "Full combo, accuracy unavailable")
    #expect(fields[2] == .percentile("Top 1%", tier: .topOne))
    #expect(fields[3] == .stars(count: 5, gold: true))
    #expect(fields[3].announcement == "5 gold stars")
    #expect(fields[4] == .season(8, current: false))
    #expect(fields[6] == .difficulty(0))
    let lastPlayed = try SongProfileCardPolicy.fields(
        for: row, chart: .lead, song: context.song,
        currentSeason: context.season, visibility: SongMetadataVisibility(),
        sortMode: .lastPlayed
    )
    #expect(lastPlayed.last?.id == .lastPlayed)
    #expect(lastPlayed.last?.announcement.contains("2026") == true)

    let first = try #require(selectedFixtureProfiles()["fixture-player-1"])
    let score = try #require(first.scoreIndex(
        requestedAccountId: "fixture-player-1"
    )["fixture-pulse"]?[.lead])
    let earlier = try SongProfileCardPolicy.fields(
        for: score, chart: .lead, song: context.song,
        currentSeason: context.season, visibility: SongMetadataVisibility()
    )
    #expect(earlier.contains(.percentile("Top 4%", tier: .topFive)))
}

@Test func selectedPlayerChangesSongScoreAndExplicitFullCombo() throws {
    let profiles = try selectedFixtureProfiles()
    let first = try #require(
        profiles["fixture-player-1"]?.scoreIndex(
            requestedAccountId: "fixture-player-1"
        )["fixture-pulse"]?[.lead]
    )
    let second = try #require(
        profiles["fixture-player-2"]?.scoreIndex(
            requestedAccountId: "fixture-player-2"
        )["fixture-pulse"]?[.lead]
    )
    #expect(first.score == 99_900)
    #expect(second.score == 99_800)
    #expect(first.isFullCombo == false)
    #expect(second.isFullCombo == true)
    #expect(first.accuracy == 979_000)
    #expect(try SongProfileCardPolicy.labels(
        for: first, chart: .lead, visibility: SongMetadataVisibility()
    ).contains("Score \(first.score.formatted())"))
    #expect(try SongProfileCardPolicy.labels(
        for: second, chart: .lead, visibility: SongMetadataVisibility()
    ).contains("Score \(second.score.formatted())"))
    #expect(try SongProfileCardPolicy.labels(
        for: second, chart: .lead, visibility: SongMetadataVisibility()
    ).contains("Top 10%"))
}

@Test func eachBackedScoreMetadataSwitchHidesOnlyItsOwnLabel() throws {
    let response = try JSONDecoder().decode(PlayerProfileResponse.self, from: Data("""
    {"accountId":"fixture-metadata","totalScores":1,"scores":[{
      "si":"fixture-pulse","ins":"01","sc":99900,"acc":979,"fc":true,
      "st":5,"dif":3,"sn":9,"rk":1,"te":26,"lp":"2026-09-26T00:00:00Z"}]}
    """.utf8))
    _ = try response.validate(requestedAccountId: "fixture-metadata")
    let score = try #require(response.scores.first)
    let all = try SongProfileCardPolicy.labels(
        for: score, chart: .lead, visibility: SongMetadataVisibility()
    )
    for required in ["Score ", "Accuracy ", "Top ", "Season ", "Expert", "stars"] {
        #expect(all.contains(where: { $0.contains(required) }))
    }
    let switches: [(WritableKeyPath<SongMetadataVisibility, Bool>, String)] = [
        (\.score, "Score "), (\.percentage, "Accuracy "),
        (\.percentile, "Top "), (\.season, "Season "),
        (\.difficulty, "Expert"), (\.stars, "stars"),
    ]
    for (key, hiddenLabel) in switches {
        var changed = SongMetadataVisibility()
        changed[keyPath: key] = false
        let labels = try SongProfileCardPolicy.labels(
            for: score, chart: .lead, visibility: changed
        )
        #expect(labels.count == all.count - (hiddenLabel == "Accuracy " ? 0 : 1))
        #expect(!labels.contains(where: { $0.contains(hiddenLabel) }))
        if hiddenLabel == "Accuracy " {
            #expect(labels.contains("Full combo"))
        }
    }
    var preference = SongMetadataVisibility()
    preference.score = false
    preference.percentage = false
    preference.percentile = false
    preference.season = false
    preference.difficulty = false
    preference.stars = false
    preference.lastPlayed = false
    let hidden = try SongProfileCardPolicy.labels(
        for: score, chart: .bass, visibility: preference
    )
    #expect(hidden == ["Bass", "Full combo"])
    var noLastPlayed = SongMetadataVisibility()
    noLastPlayed.lastPlayed = false
    let lastPlayed = try SongProfileCardPolicy.labels(
        for: score, chart: .lead, visibility: noLastPlayed, sortMode: .lastPlayed
    )
    #expect(lastPlayed.last?.contains("2026") == true)
    #expect(preference.intensity)
    preference.intensity = false
    #expect(!preference.intensity)
}

@Test func missingMetadataAndInvalidDatesNeverInventACorrectPlayerScore() throws {
    let response = try JSONDecoder().decode(PlayerProfileResponse.self, from: Data("""
    {"accountId":"fixture-empty-metadata","totalScores":1,"scores":[{
      "si":"fixture-pulse","ins":"02","sc":0,"fc":false,"lp":"not-a-date"}]}
    """.utf8))
    _ = try response.validate(requestedAccountId: "fixture-empty-metadata")
    let score = try #require(response.scores.first)
    let labels = try SongProfileCardPolicy.labels(
        for: score, chart: .bass, visibility: SongMetadataVisibility()
    )
    #expect(labels == ["Bass"])
    #expect(!labels.contains(where: { $0.contains("Accuracy") || $0.contains("Top ") }))
}

/// Valid historical time wins over raw time, including real seven-digit ISO seconds.
@Test func validLastPlayedDateTakesPriorityWithoutLosingFractionalWireDates() throws {
    let response = try JSONDecoder().decode(PlayerProfileResponse.self, from: Data("""
    {"accountId":"fixture-date","totalScores":1,"scores":[{
      "si":"fixture-pulse","ins":"01","sc":99900,
      "lp":"2024-09-20T12:34:56.1234567Z",
      "vlp":"2026-09-20T12:34:56.1234567Z"}]}
    """.utf8))
    _ = try response.validate(requestedAccountId: "fixture-date")
    let score = try #require(response.scores.first)
    let labels = try SongProfileCardPolicy.labels(
        for: score, chart: .lead, visibility: SongMetadataVisibility(),
        sortMode: .lastPlayed
    )
    let date = try #require(labels.last)
    #expect(date.contains("2026"))
    #expect(!date.contains("2024"))
    #expect(!date.contains("unavailable"))
}

/// A real SwiftUI host must lay out each selected and unavailable score state.
@MainActor
@Test func profileSummaryStatesRenderWithoutInventingAnonymousScores() throws {
    let profiles = try selectedFixtureProfiles()
    let first = try #require(profiles["fixture-player-1"])
    let score = try #require(first.scores.first)
    let searched = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
    {"accountId":"fixture-player-1","displayName":"Fixture Player 1"}
    """.utf8))
    let player = try SelectedPlayerIdentity(searchResult: searched)
    for state: SelectedPlayerLoadState in [
        .loading, .available, .syncing, .failed("Synthetic 403")
    ] {
        let summary = SongProfileSummary(
            player: player, chart: .lead, chartAvailable: true,
            score: state == .available ? score : nil, state: state,
            visibility: SongMetadataVisibility(),
            songId: "fixture-pulse"
        )
        let rendered = ImageRenderer(content: summary.frame(width: 390, height: 110))
        rendered.scale = 1
        #expect(rendered.cgImage?.width == 390)
    }
}

/// Invalid field identities must never read like a real tier or made-up percentage.
@Test func invalidMetadataFieldsStayExplicitInSpeechAndFallbacks() {
    let difficulty = SongMetadataField.difficulty(-1)
    #expect(difficulty.announcement == "Invalid game difficulty -1")
    #expect(difficulty.plainLabel == "Invalid game difficulty -1")
    let unknown = SongMetadataField.accuracy(
        nil, fullCombo: false, percentageVisible: true, tint: nil
    )
    #expect(unknown.announcement == "Accuracy unavailable")
    #expect(unknown.plainLabel == "Accuracy unavailable")
}
