import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

@Suite("Suggestions in-place reconciliation")
struct SuggestionsInPlaceReconcileTests {
    private func song(_ id: String, title: String = "Song") throws -> Song {
        try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"\(id)","title":"\(title)","artist":"Fixture","difficulty":{"guitar":4}}
        """.utf8))
    }

    private func score() throws -> PlayerScore {
        try JSONDecoder().decode(PlayerScore.self, from: Data("""
        {"si":"a","ins":"01","sc":10,"acc":95,"fc":false,"st":3}
        """.utf8))
    }

    @Test func rivalUpdatesDoNotShuffleOrDuplicatePipelines() throws {
        let generator = SuggestionGenerator(options: .init(seed: 7, disableSkipping: true, fixedDisplayCount: 2))
        let songs = try [song("a"), song("b"), song("c")]
        generator.setSource(songs: songs, scoresIndex: [:])
        let first = generator.getNext(1)
        let rival = RivalInfo(accountId: "r", displayName: "Rival", direction: "above", sharedSongCount: 1, aheadCount: 1, behindCount: 0)
        let match = RivalSongMatch(rival: rival, songId: "a", instrument: .lead, userRank: 3, rivalRank: 2, rankDelta: 1, userScore: nil, rivalScore: nil)
        let data = RivalDataIndex(songRivals: [rival], byRival: ["r": [match]], closestRivalBySong: [RivalDataIndex.closestKey("a", .lead): match])
        generator.updateRivalDataInPlace(data)
        generator.updateRivalDataInPlace(data)
        let next = (0..<20).flatMap { _ in generator.getNext(10) }
        #expect(Set(next.map(\.key)).count == next.count)
        #expect(Set((first + next).map(\.key)).count == (first + next).count)
    }

    @Test func projectsSongScoreAndRivalFieldsAndDropsInvalidatedRows() throws {
        let a = try song("a"), b = try song("b")
        let item = SuggestionSongItem(song: a, instrument: .lead, stars: 1, rivalAccountId: "r")
        let category = SuggestionCategory(key: "key", title: "Title", description: "Description", type: .songRivals, instrument: nil, songs: [item])
        let score = try score()
        let rival = RivalInfo(accountId: "r", displayName: "New name", direction: "above", sharedSongCount: 1, aheadCount: 1, behindCount: 0)
        let match = RivalSongMatch(rival: rival, songId: "a", instrument: .lead, userRank: 4, rivalRank: 2, rankDelta: 2, userScore: nil, rivalScore: nil)
        let data = RivalDataIndex(songRivals: [rival], byRival: ["r": [match]], closestRivalBySong: [:])
        let next = try #require(SuggestionPageSource.project(category, songs: [try song("a", title: "New title"), b],
            scores: ["a": [.lead: score]], rivals: data))
        #expect(next.id == category.id)
        #expect(next.songs.first?.song.title == "New title")
        #expect(next.songs.first?.stars == 3)
        #expect(next.songs.first?.rivalName == "New name")
        #expect(next.songs.first?.rivalRankDelta == 2)
        #expect(SuggestionPageSource.project(category, songs: [b], scores: [:], rivals: data) == nil)
        #expect(SuggestionPageSource.project(category, songs: [a], scores: [:], rivals: .empty) == nil)
        #expect(SuggestionPageSource.project(category, songs: [a], scores: [:], rivals: data)?.songs.first?.stars == nil)
    }

    @Test func retainedSourceProjectsLookaheadAndLoadedState() async throws {
        let source = SuggestionPageSource(season: 1, generation: 1, fixedDisplayCount: 2, lookahead: 1)
        let a = try song("a"), b = try song("b")
        await source.prepare(songs: [a, b], candidates: nil, scores: [:], rivals: nil)
        _ = await source.next(1, generation: 1)
        await source.settleLookahead()
        await source.reconcile(songs: [try song("a", title: "Updated"), b], candidates: nil, scores: [:], rivals: nil)
        let next = await source.next(1, generation: 1)
        #expect(next?.allSatisfy { $0.songs.allSatisfy { $0.song.title != "Song" || $0.song.songId == "b" } } == true)
    }

    @Test func reconcileDropsRemovedCandidateSongsFromBufferedLookahead() async throws {
        let source = SuggestionPageSource(season: 1, generation: 1, fixedDisplayCount: 2, lookahead: 1)
        let a = try song("a", title: "Shop A"), b = try song("b", title: "Shop B")
        await source.prepare(songs: [a, b], candidates: ["a", "b"], scores: [:], rivals: nil)
        _ = await source.next(1, generation: 1)
        await source.settleLookahead()
        await source.reconcile(songs: [a, b], candidates: ["b"], scores: [:], rivals: nil)
        let next = await source.next(1, generation: 1) ?? []
        #expect(!next.isEmpty)
        #expect(next.allSatisfy { $0.songs.allSatisfy { $0.song.songId == "b" } })
    }

    @Test func bandProjectionPreservesNilInstrumentMetadataAndPrunesInvalidatedRows() throws {
        let song = try song("a")
        let original = try JSONDecoder().decode(BandSongPerformanceEntry.self, from: Data("""
        {"songId":"a","rank":1,"totalEntries":10,"percentile":4.5,"score":100,"accuracy":95,"isFullCombo":false,"stars":5,"season":1}
        """.utf8))
        let next = try JSONDecoder().decode(BandSongPerformanceEntry.self, from: Data("""
        {"songId":"a","rank":1,"totalEntries":10,"percentile":3.5,"score":100,"accuracy":97,"isFullCombo":true,"stars":6,"season":2}
        """.utf8))
        let item = SuggestionSongItem(song: song, instrument: nil, stars: 5, percent: 95, fullCombo: false, percentileDisplay: "Top 5%")
        let category = SuggestionCategory(key: "band_star_progress", title: "Band", description: "Band", type: .starProgress, instrument: nil, songs: [item])
        let projected = try #require(SuggestionPageSource.project(category, songs: [song], scores: SuggestionBandAdapter.scoresIndex(from: ["a": original], songs: [song]), currentSeason: 2))
        #expect(projected.songs.first?.instrument == nil)
        #expect(projected.songs.first?.stars == 5)
        #expect(projected.songs.first?.percent == 95)
        #expect(projected.songs.first?.fullCombo == false)
        #expect(projected.songs.first?.percentileDisplay == "Top 5%")
        #expect(SuggestionPageSource.project(category, songs: [song], scores: SuggestionBandAdapter.scoresIndex(from: ["a": next], songs: [song]), currentSeason: 2) == nil)
    }

    @MainActor
    @Test func itemShopCandidatesCanChangeWithoutInvalidatingMountedMix() async throws {
        let model = SuggestionsViewModel(filter: SuggestionFilterSettings())
        model.restrictCandidates(to: ["a"], publicationId: 1)
        #expect(model.candidateSongIds == ["a"])
        model.restrictCandidates(to: ["b"], publicationId: 1)
        #expect(model.candidateSongIds == ["b"])
        #expect(model.loadState == .idle)
        let source = SuggestionPageSource(season: 1, generation: 1, fixedDisplayCount: 2, lookahead: 0)
        let a = try song("a"), b = try song("b")
        await source.prepare(songs: [a, b], candidates: nil, scores: [:], rivals: nil)
        let category = try #require(await source.next(1, generation: 1)?.first)
        let projected = await source.project([category], songs: [b], scores: [:])
        #expect(projected.allSatisfy { $0.songs.allSatisfy { $0.song.songId == "b" } })
    }

    @Test func reconcileWithNilRivalsPurgesRetainedRivalRowsAndStopsFutureRivalCards() async throws {
        let a = try song("a"), b = try song("b"), c = try song("c"), d = try song("d")
        let rivals = try JSONDecoder().decode(RivalsAllResponse.self, from: Data(#"""
        {"accountId":"p1","songs":["a","b","c","d"],"combos":[{"combo":"01","above":[{"accountId":"r1","displayName":"Old Rival","direction":"above","sharedSongCount":4,"aheadCount":4,"behindCount":0,"rivalScore":100,"samples":[{"s":0,"i":"Solo_Guitar","ur":5,"rr":2},{"s":1,"i":"Solo_Guitar","ur":5,"rr":2},{"s":2,"i":"Solo_Guitar","ur":5,"rr":2},{"s":3,"i":"Solo_Guitar","ur":5,"rr":2}]}],"below":[]}]}
        """#.utf8))
        let source = SuggestionPageSource(season: 2, generation: 1, fixedDisplayCount: 2, lookahead: 1)
        await source.prepare(songs: [a, b, c, d], candidates: nil, scores: [:], rivals: rivals)
        let mounted = await source.next(20, generation: 1) ?? []
        #expect(mounted.contains { $0.type == .songRivals })
        await source.settleLookahead()

        // Publication rollover where next publication has disabled/mismatched rivals (rivals == nil).
        await source.reconcile(songs: [a, b, c, d], candidates: nil, scores: [:], rivals: nil, currentSeason: 2)
        let projected = await source.project(mounted, songs: [a, b, c, d], scores: [:], currentSeason: 2)
        #expect(projected.allSatisfy { $0.type != .songRivals })
        #expect(projected.flatMap(\.songs).allSatisfy { $0.rivalAccountId == nil && $0.rivalName == nil && $0.rivalRankDelta == nil })
        let subsequent = await source.next(30, generation: 1) ?? []
        #expect(subsequent.allSatisfy { $0.type != .songRivals })
    }

    @MainActor
    @Test func refreshInPlacePreservesMountedBandMixWhileUpdatingMetadataAndPruningRows() async throws {
        // 90 qualifying near-FC rows ensure deterministic emission (>= 80 fresh pool -> 100% probability).
        let initialEntries = WS8SuggestionsFixture.deterministicBandEntriesJSON(count: 90)
        let (session, transport, root) = try await WS8SuggestionsFixture.session(
            publication: 7, band: true, subjectPublication: 7, bandEntriesJSON: initialEntries, songCount: 180
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let model = SuggestionsViewModel(filter: .defaults(), fixedDisplayCount: 2)
        await model.ensureLoaded(session: session)
        #expect(model.loadState == .loaded)
        #expect(model.categories.count == SuggestionsViewModel.bandPageSize)
        await model.loadMore()
        #expect(model.categories.count == 6)
        let initialMix = model.mixGeneration
        let initialOrder = model.categories.map(\.key)
        let initialIDs = model.categories.map(\.id)
        let nearFcBefore = try #require(model.categories.first { $0.key == "band_near_fc" })
        let rankImproveBefore = try #require(model.categories.first { $0.key == "band_rank_improve" })
        #expect(nearFcBefore.songs.count == 2)
        let keptSongId = nearFcBefore.songs[0].song.songId
        let prunedSongId = nearFcBefore.songs[1].song.songId
        let rankSongId = rankImproveBefore.songs[0].song.songId
        #expect(nearFcBefore.songs[0].percent == 95)
        #expect(nearFcBefore.songs[0].stars == 5)
        #expect(nearFcBefore.songs[0].percentileDisplay == "Top 15%")
        #expect(rankImproveBefore.songs[0].fullCombo == false)

        // Update keptSongId (still near FC, with updated stars/accuracy/percentile),
        // promote prunedSongId to FC (pruned from band_near_fc),
        // and update rankSongId to FC (retained in band_rank_improve with updated fullCombo/stars/accuracy) at pub 8.
        let updatedItems = (1...90).map { i -> String in
            let id = "s\(i)"
            if id == keptSongId {
                return "{\"songId\":\"\(id)\",\"rank\":4,\"totalEntries\":100,\"percentile\":4.5,\"score\":108,\"accuracy\":970000,\"isFullCombo\":false,\"stars\":6,\"season\":1}"
            }
            if id == prunedSongId {
                return "{\"songId\":\"\(id)\",\"rank\":1,\"totalEntries\":100,\"percentile\":1.0,\"score\":120,\"accuracy\":1000000,\"isFullCombo\":true,\"stars\":6,\"season\":2}"
            }
            if id == rankSongId {
                return "{\"songId\":\"\(id)\",\"rank\":14,\"totalEntries\":100,\"percentile\":14.0,\"score\":115,\"accuracy\":1000000,\"isFullCombo\":true,\"stars\":6,\"season\":1}"
            }
            return "{\"songId\":\"\(id)\",\"rank\":11,\"totalEntries\":100,\"percentile\":11.0,\"score\":100,\"accuracy\":950000,\"isFullCombo\":false,\"stars\":5,\"season\":1}"
        }
        let updatedEntries = "[\(updatedItems.joined(separator: ","))]"
        try await WS8SuggestionsFixture.advanceOfflineSongs(session, publication: 8, count: 180)
        try await WS8SuggestionsFixture.seed(session.offlineStore, publication: 8, band: true, bandEntriesJSON: updatedEntries)
        await session.refreshSelectedBand()
        await model.refreshInPlace(session: session)

        #expect(model.mixGeneration == initialMix)
        #expect(model.loadState == .loaded)
        #expect(model.retainedPause == nil)
        #expect(model.categories.map(\.key) == initialOrder)
        #expect(model.categories.map(\.id) == initialIDs)
        let nearFcAfter = try #require(model.categories.first { $0.key == "band_near_fc" })
        #expect(nearFcAfter.id == nearFcBefore.id)
        #expect(nearFcAfter.songs.map(\.song.songId) == [keptSongId])
        #expect(nearFcAfter.songs.first?.percent == 97)
        #expect(nearFcAfter.songs.first?.stars == 6)
        #expect(nearFcAfter.songs.first?.percentileDisplay == "Top 5%")
        #expect(nearFcAfter.songs.first?.fullCombo == false)
        #expect(nearFcAfter.songs.first?.instrument == nil)
        let rankImproveAfter = try #require(model.categories.first { $0.key == "band_rank_improve" })
        let updatedRankSong = try #require(rankImproveAfter.songs.first { $0.song.songId == rankSongId })
        #expect(updatedRankSong.fullCombo == true)
        #expect(updatedRankSong.stars == 6)
        #expect(updatedRankSong.percent == 100)
        #expect(updatedRankSong.percentileDisplay == "Top 15%")
        #expect(updatedRankSong.instrument == nil)
        #expect(transport.requests == 0)
    }
}
