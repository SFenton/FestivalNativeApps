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
}
