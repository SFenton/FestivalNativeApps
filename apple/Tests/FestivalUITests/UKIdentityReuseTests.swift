import Testing
@testable import FestivalUI

@Suite("UIKit identity reuse")
struct UKIdentityReuseTests {
    @Test("Identity reuse is capped, stable, deterministic and resettable")
    func poolIsStableAndBounded() {
        var pool = UKIdentityReusePool<String>(identifierPrefix: "UKNotificationCell", capacity: 3)
        let ids = ["first", "second", "third", "overflow-1", "overflow-2"]
        let identifiers = ids.map { pool.identifier(for: $0) }
        #expect(pool.capacity == 3)
        #expect(pool.allIdentifiers == [
            "UKNotificationCell.0", "UKNotificationCell.1", "UKNotificationCell.2",
        ])
        #expect(identifiers == [
            "UKNotificationCell.0",
            "UKNotificationCell.1",
            "UKNotificationCell.2",
            "UKNotificationCell.2",
            "UKNotificationCell.2",
        ])
        #expect(pool.identifier(for: "first") == "UKNotificationCell.0")
        #expect(pool.identifier(for: "overflow-2") == "UKNotificationCell.2")

        pool.reset()
        #expect(pool.identifier(for: "after-reset") == "UKNotificationCell.0")
        #expect(pool.identifier(for: "after-reset") == "UKNotificationCell.0")
    }

    @Test("P4 keeps 60 identifiers and one deterministic overflow slot")
    func poolUsesP4Identifiers() {
        var pool = UKIdentityReusePool<String>(
            identifierPrefix: "UKNotificationCell",
            capacity: UKIdentityReusePool<String>.defaultCapacity
        )
        let ids = (0..<(pool.capacity + 4)).map { "notification-\($0)" }
        let identifiers = ids.map { pool.identifier(for: $0) }
        #expect(pool.capacity == 60)
        #expect(pool.allIdentifiers == (0..<60).map { "UKNotificationCell.\($0)" })
        #expect(Set(identifiers).count == 60)
        #expect(identifiers[58] == "UKNotificationCell.58")
        #expect(identifiers[59] == "UKNotificationCell.59")
        #expect(identifiers[59] == identifiers[60])
        #expect(pool.identifier(for: ids[0]) == identifiers[0])
    }

    @Test("Identity LRU evicts oldest unprotected values and purges on reset")
    func lruEvictsOnlyUnprotectedValues() {
        var cache = UKIdentityLRU<String, Int>(capacity: 3)
        #expect(cache.set(1, for: "one").isEmpty)
        #expect(cache.set(2, for: "two").isEmpty)
        #expect(cache.set(3, for: "three").isEmpty)
        #expect(cache.value(for: "one") == 1)
        #expect(cache.set(4, for: "four") == [2])
        #expect(cache.identities == ["one", "three", "four"])
        #expect(cache.set(5, for: "five", protected: ["one", "three", "four"]) == [5])
        #expect(cache.identities == ["one", "three", "four"])
        #expect(cache.removeAll(except: ["three"]) == [1, 4])
        #expect(cache.identities == ["three"])
        cache.removeAll()
        #expect(cache.count == 0)
    }

    @Test("Fitted-height cache refreshes LRU order and invalidates completely")
    func fittedHeightCacheIsBounded() {
        var cache = UKFittedHeightCache<String>(capacity: 2)
        cache.set(72, for: "first")
        cache.set(88, for: "second")
        #expect(cache.value(for: "first") == 72)
        cache.set(104, for: "third")
        #expect(cache.value(for: "second") == nil)
        #expect(cache.value(for: "third") == 104)
        cache.removeAll()
        #expect(cache.value(for: "first") == nil)
        #expect(cache.value(for: "third") == nil)
    }
}
