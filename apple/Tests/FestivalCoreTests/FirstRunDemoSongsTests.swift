import Foundation
import Testing
@testable import FestivalCore

// MARK: - Fixtures

private func song(_ id: String, artist: String = "Band", art: String? = "art/\(UUID()).jpg") throws -> Song {
    var record: [String: Any] = ["songId": id, "title": "Title \(id)", "artist": artist]
    if let art { record["albumArt"] = art }
    return try JSONDecoder().decode(Song.self, from: JSONSerialization.data(withJSONObject: record))
}

private func offer(
    _ id: String, new: Bool = false, leaving: Bool = false
) throws -> ShopSong {
    let object: [String: Any] = [
        "songId": id, "title": "Title \(id)", "artist": "Band",
        "albumArt": "shop/\(id).jpg", "isNew": new, "leavingTomorrow": leaving,
        "shopUrl": "https://www.fortnite.com/item-shop/jam-tracks/\(id)",
    ]
    return try JSONDecoder().decode(ShopSong.self, from: JSONSerialization.data(withJSONObject: object))
}

// MARK: - Picking

@Suite("FirstRunDemoSongs")
struct FirstRunDemoSongsTests {
    @Test("Epic Games songs with art come first, then other songs with art, in catalogue order")
    func prefersEpicGamesSongs() throws {
        let catalog = try [
            song("a"), song("b", artist: "Epic Games"), song("c", art: nil),
            song("d", artist: "Lennox & Epic Games"), song("e"),
        ]
        let picked = FirstRunDemoSongs.pick(from: catalog, count: 3)
        #expect(picked.map(\.songId) == ["b", "d", "a"])
    }

    @Test("Songs without artwork are never picked, even when that leaves fewer than requested")
    func requiresArtwork() throws {
        let catalog = try [song("a", art: nil), song("b", art: ""), song("c")]
        #expect(FirstRunDemoSongs.pick(from: catalog, count: 3).map(\.songId) == ["c"])
        #expect(FirstRunDemoSongs.pick(from: [], count: 3).isEmpty)
    }

    @Test("Preferred IDs (Item Shop) lead in their own order and are not repeated")
    func preferredIdsFirst() throws {
        let catalog = try [song("a", artist: "Epic Games"), song("b"), song("c"), song("d", art: nil)]
        let picked = FirstRunDemoSongs.pick(
            from: catalog, count: 4, preferring: ["c", "missing", "d", "c", "b"]
        )
        #expect(picked.map(\.songId) == ["c", "b", "a"])
    }

    @Test("Count bounds the result; non-positive counts return nothing")
    func countBounds() throws {
        let catalog = try (0..<10).map { try song("s\($0)") }
        #expect(FirstRunDemoSongs.pick(from: catalog, count: 4).count == 4)
        #expect(FirstRunDemoSongs.pick(from: catalog, count: 0).isEmpty)
        #expect(FirstRunDemoSongs.pick(from: catalog, count: -2).isEmpty)
    }

    @Test("Duplicate catalogue IDs appear once")
    func deduplicates() throws {
        let catalog = try [song("a"), song("a"), song("b")]
        #expect(FirstRunDemoSongs.pick(from: catalog, count: 3).map(\.songId) == ["a", "b"])
    }

    @Test("The session projection is art-bearing, ordered, distinct and bounded")
    func boundedSessionProjection() throws {
        let songs = try (0..<(FirstRunDemoSongs.sessionPoolSize + 25)).map { try song("s\($0)") }
        let pool = try FirstRunDemoSongs.sessionPool(from: [song("dup", art: nil)] + songs + songs)
        #expect(pool.count == FirstRunDemoSongs.sessionPoolSize)
        #expect(pool.map(\.songId) == (0..<FirstRunDemoSongs.sessionPoolSize).map { "s\($0)" })
    }

    @Test("The Epic-only picker has no non-Epic fallback")
    func epicOnlyPicker() throws {
        let catalog = try [song("other"), song("epic-1", artist: "Epic Games"), song("epic-2", artist: "Epic Games UK")]
        #expect(
            FirstRunDemoSongs.pickEpicOnly(from: catalog, count: 8).map(\.songId)
                == ["epic-1", "epic-2"]
        )
    }

    // MARK: Shop row family

    @Test("Highlight samples alternate real membership and never claim a non-Shop row")
    func highlightSamples() throws {
        let catalog = try ["member", "plain", "second-member"].map { try song($0) }
        let offers = try ["member", "second-member"].reduce(into: [String: ShopSong]()) {
            $0[$1] = try offer($1)
        }
        let samples = try #require(FirstRunDemoSongs.shopHighlightSamples(from: catalog, offers: offers))
        #expect(samples.map(\.song.songId) == ["member", "plain", "second-member"])
        #expect(samples.map(\.phase) == [.inShop, .plain, .inShop])
        #expect(FirstRunDemoSongs.shopHighlightSamples(from: catalog, offers: [:]) == nil)
    }

    @Test("New samples simulate exhausted gold slots only after a valid Shop is loaded")
    func newSamples() throws {
        let catalog = try ["new", "regular", "plain"].map { try song($0) }
        let offers = try [
            offer("new", new: true),
            offer("regular"),
        ].reduce(into: [String: ShopSong]()) { $0[$1.songId] = $1 }
        let set = try #require(FirstRunDemoSongs.newInShopSamples(from: catalog, offers: offers, capacity: 4))
        #expect(set.samples.map(\.song.songId) == ["new", "regular", "plain"])
        #expect(set.samples.map(\.phase) == [.highlighted(.new), .inShop, .plain])
        #expect(!set.isSimulated)
        #expect(FirstRunDemoSongs.newInShopSamples(
            from: catalog, offers: ["regular": offers["regular"]!], capacity: 4
        )?.isSimulated == true)
        #expect(FirstRunDemoSongs.newInShopSamples(
            from: catalog, offers: [:], capacity: 4
        ) == nil)
    }

    @Test("Item Shop overview uses Shop-only art when matched, otherwise the catalogue")
    func itemShopPool() throws {
        let catalog = try ["a", "b", "c", "d"].map { try song($0) }
        let members = FirstRunDemoSongs.pickItemShop(
            from: catalog, shopIDs: ["b", "d"], count: 4, seed: 7
        )
        #expect(Set(members.map(\.songId)) == ["b", "d"])
        let fallback = FirstRunDemoSongs.pickItemShop(
            from: catalog, shopIDs: ["missing"], count: 4, seed: 7
        )
        #expect(Set(fallback.map(\.songId)) == ["a", "b", "c", "d"])
        #expect(
            FirstRunDemoSongs.pickItemShop(
                from: catalog, shopIDs: ["b", "d"], count: 4, seed: 7
            ) == members
        )
        let ten = try (0..<10).map { try song("item-\($0)") }
        #expect(
            FirstRunDemoSongs.pickItemShop(
                from: ten, shopIDs: [], count: 10, seed: 7
            ) != FirstRunDemoSongs.pickItemShop(
                from: ten, shopIDs: [], count: 10, seed: 8
            )
        )
        #expect(FirstRunDemoSongs.pickItemShop(
            from: catalog, shopIDs: [], count: 0, seed: 7
        ).isEmpty)
    }

    @Test("A New song that is also Leaving is never given the gold lesson tone")
    func newAndLeavingPrecedence() throws {
        let catalog = try [song("both"), song("plain")]
        let offers = [
            "both": try offer("both", new: true, leaving: true),
        ]
        let simulated = try #require(FirstRunDemoSongs.newInShopSamples(
            from: catalog, offers: offers, capacity: 3
        ))
        #expect(simulated.isSimulated)
        #expect(simulated.samples.first?.phase == .highlighted(.new))
    }

    @Test("Leaving samples reserve red for genuinely leaving rows and plain backfill")
    func leavingSamples() throws {
        let catalog = try ["leaving", "regular", "plain"].map { try song($0) }
        let offers = try [
            offer("leaving", leaving: true),
            offer("regular"),
        ].reduce(into: [String: ShopSong]()) { $0[$1.songId] = $1 }
        let set = try #require(
            FirstRunDemoSongs.leavingTomorrowSamples(from: catalog, offers: offers, capacity: 4)
        )
        #expect(set.samples.map(\.song.songId) == ["leaving", "plain", "regular"])
        #expect(set.samples.map(\.phase) == [
            .highlighted(.leavingTomorrow), .highlighted(.leavingTomorrow), .plain,
        ])
        #expect(set.isSimulated)
        #expect(FirstRunDemoSongs.leavingTomorrowSamples(
            from: catalog, offers: ["regular": offers["regular"]!], capacity: 4
        )?.isSimulated == true)
        #expect(FirstRunDemoSongs.leavingTomorrowSamples(
            from: catalog, offers: [:], capacity: 4
        ) == nil)
    }

    @Test("Shop Leaving uses red, green and plain web-cycle positions")
    func leavingWebCycle() throws {
        let catalog = try ["leaving", "regular", "plain"].map { try song($0) }
        let offers = try [
            offer("leaving", leaving: true),
            offer("regular"),
        ].reduce(into: [String: ShopSong]()) { $0[$1.songId] = $1 }
        let set = try #require(FirstRunDemoSongs.leavingTomorrowSamples(
            from: catalog, offers: offers, capacity: 3, usesWebCycle: true
        ))
        #expect(set.samples.map(\.song.songId) == ["leaving", "regular", "plain"])
        #expect(set.samples.map(\.phase) == [
            .highlighted(.leavingTomorrow), .inShop, .plain,
        ])
        #expect(!set.isSimulated)
    }

    @Test("Songs Leaving fills simulated red slots from non-Shop songs before Shop members")
    func leavingNonShopRedPreference() throws {
        let catalog = try ["regular", "plain"].map { try song($0) }
        let offers = ["regular": try offer("regular")]
        let set = try #require(FirstRunDemoSongs.leavingTomorrowSamples(
            from: catalog, offers: offers, capacity: 2, usesWebCycle: false
        ))
        #expect(set.samples.map(\.song.songId) == ["plain", "regular"])
        #expect(set.samples.map(\.phase) == [
            .highlighted(.leavingTomorrow), .plain,
        ])
        #expect(set.isSimulated)
    }

    @Test("Shop Leaving preserves the red, green and plain web cycle for simulated slots")
    func leavingSimulatedWebCycle() throws {
        let catalog = try ["regular", "plain"].map { try song($0) }
        let offers = ["regular": try offer("regular")]
        let set = try #require(FirstRunDemoSongs.leavingTomorrowSamples(
            from: catalog, offers: offers, capacity: 3, usesWebCycle: true
        ))
        #expect(set.samples.map(\.song.songId) == ["plain", "regular"])
        #expect(set.samples.map(\.phase) == [
            .highlighted(.leavingTomorrow), .inShop,
        ])
        #expect(set.isSimulated)
    }

    // MARK: Placeholders

    @Test("Placeholders carry no artwork or metadata and are flagged for redaction")
    func placeholders() {
        let placeholders = FirstRunDemoSongs.placeholders(count: 6)
        #expect(placeholders.count == 6)
        #expect(Set(placeholders.map(\.songId)).count == 6)
        #expect(placeholders.allSatisfy { $0.isFirstRunPlaceholder })
        #expect(placeholders.allSatisfy { $0.albumArt == nil && $0.year == nil && $0.durationSeconds == nil })
        #expect(FirstRunDemoSongs.placeholders(count: 0).isEmpty)
    }

    @Test("Catalogue songs are not placeholders, and placeholders are never picked")
    func placeholdersExcludedFromPick() throws {
        let catalogueSong = try song("a")
        #expect(!catalogueSong.isFirstRunPlaceholder)
        #expect(FirstRunDemoSongs.pick(from: FirstRunDemoSongs.placeholders(count: 3), count: 3).isEmpty)
    }
}
