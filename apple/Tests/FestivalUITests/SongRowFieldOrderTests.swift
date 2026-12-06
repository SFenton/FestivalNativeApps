import Testing
import Foundation
import FestivalCore
@testable import FestivalUI

@Suite("SongRowFieldOrder")
struct SongRowFieldOrderTests {
    private let fields: [SongMetadataField] = [
        .score(100),
        .accuracy(900_000, fullCombo: false, percentageVisible: true, tint: nil),
        .percentile("Top 10%", tier: .ordinary),
        .stars(count: 4, gold: false),
        .season(8, current: false),
        .intensity(3),
        .difficulty(2),
        .lastPlayed("Sep 20, 2026"),
        .maxScore(text: "90.0%", percent: 90),
    ]

    @Test func activeSortKeyLeadsTheRow() {
        let order = MetadataField.defaultSongRowOrder
        #expect(SongRowFieldOrder.order(fields, settingsOrder: order, sortMode: .percentage).first?.id == .accuracy)
        #expect(SongRowFieldOrder.order(fields, settingsOrder: order, sortMode: .season).first?.id == .season)
        #expect(SongRowFieldOrder.order(fields, settingsOrder: order, sortMode: .intensity).first?.id == .intensity)
        #expect(SongRowFieldOrder.order(fields, settingsOrder: order, sortMode: .difficulty).first?.id == .difficulty)
        #expect(SongRowFieldOrder.order(fields, settingsOrder: order, sortMode: .lastPlayed).first?.id == .lastPlayed)
    }

    @Test func maxSortsLeadWithScoreAndMetric() {
        let maxFields = SongRowFieldOrder.order(
            fields, settingsOrder: [.lastPlayed, .stars, .score],
            sortMode: .maxDistance
        )
        #expect(maxFields.prefix(2).map(\.id) == [.score, .maxScore])
    }

    @Test func catalogueAndPausedTitleKeepSettingsOrder() {
        let custom: [MetadataField] = [.stars, .lastPlayed, .score]
        for mode: SongSortMode in [.title, .artist, .year, .duration, .shop, .hasFC] {
            let ordered = SongRowFieldOrder.order(
                fields, settingsOrder: custom, sortMode: mode
            )
            #expect(ordered.prefix(3).map(\.id) == [.stars, .lastPlayed, .score])
        }
    }

    @Test func maxScoreFieldsShowScoreOverMaxAndSignedMetric() throws {
        let song = try #require(JSONDecoder().decode(SongsResponse.self, from: Data("""
        {"count":1,"songs":[{"songId":"max","title":"Max","artist":"Fixture",
          "maxScores":{"Solo_Guitar":1000}}]}
        """.utf8)).songs.first)
        let profile = try JSONDecoder().decode(PlayerProfileResponse.self, from: Data("""
        {"accountId":"max","displayName":"Max","totalScores":1,
         "scores":[{"si":"max","ins":"01","sc":1120}]}
        """.utf8))
        let score = try #require(profile.scoreIndex(requestedAccountId: "max")["max"]?[.lead])
        let visibility = SongMetadataVisibility(score: false)
        let percent = try SongProfileCardPolicy.fields(
            for: score, chart: .lead, song: song, currentSeason: nil,
            visibility: visibility, sortMode: .maxDistance
        )
        #expect(percent.first == .scoreOverMax(score: 1_120, max: 1_000))
        guard case let .maxScore(percentText, percentValue) = try #require(percent.last) else {
            Issue.record("Missing max percent field")
            return
        }
        #expect(percentText == "112.0%")
        #expect(abs(try #require(percentValue) - 112) < 0.0001)
        let difference = try SongProfileCardPolicy.fields(
            for: score, chart: .lead, song: song, currentSeason: nil,
            visibility: visibility, sortMode: .maxScoreDiff
        )
        guard case let .maxScore(differenceText, differencePercent) = try #require(difference.last) else {
            Issue.record("Missing max difference field")
            return
        }
        #expect(differenceText == "+120")
        #expect(abs(try #require(differencePercent) - 112) < 0.0001)
    }

    @Test func maxScoreTintBlendsToContrastSafeEndpoints() {
        let red = try! #require(SongMaxScoreColor.tint(percent: 0))
        let green = try! #require(SongMaxScoreColor.tint(percent: 100))
        #expect(red == SongMaxScoreTint(red: 220, green: 40, blue: 40))
        #expect(green == SongMaxScoreTint(red: 34, green: 139, blue: 34))
        #expect(!red.usesDarkText)
        #expect(green.usesDarkText)
        #expect(SongMaxScoreColor.tint(percent: nil) == nil)
    }
}
