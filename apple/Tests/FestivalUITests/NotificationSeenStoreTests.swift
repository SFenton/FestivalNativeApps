import Foundation
import Testing
@testable import FestivalUI

// MARK: - NotificationSeenStore

@Test func unmarkedGuidsAreUnread() throws {
    let suite = "fst.tests.notifications.\(UUID().uuidString)"
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }

    let unread = NotificationSeenStore.unreadIds(
        current: ["a", "b", "c"], accountId: "acc-1", defaults: store
    )
    #expect(unread == ["a", "b", "c"])
}

@Test func markSeenRemovesFromUnreadForThatAccountOnly() throws {
    let suite = "fst.tests.notifications.\(UUID().uuidString)"
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }

    NotificationSeenStore.markSeen(
        ["a"], current: ["a", "b"], accountId: "acc-1", defaults: store
    )
    let unreadForAcc1 = NotificationSeenStore.unreadIds(
        current: ["a", "b"], accountId: "acc-1", defaults: store
    )
    #expect(unreadForAcc1 == ["b"])

    // A different account's seen state is independent.
    let unreadForAcc2 = NotificationSeenStore.unreadIds(
        current: ["a", "b"], accountId: "acc-2", defaults: store
    )
    #expect(unreadForAcc2 == ["a", "b"])
}

@Test func resetMakesEveryAccountsRowsUnreadAgain() throws {
    let suite = "fst.tests.notifications.\(UUID().uuidString)"
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }

    NotificationSeenStore.markSeen(
        ["a", "b"], current: ["a", "b"], accountId: "acc-1", defaults: store
    )
    NotificationSeenStore.markSeen(
        ["c"], current: ["c"], accountId: "acc-2", defaults: store
    )
    NotificationSeenStore.reset(defaults: store)

    #expect(NotificationSeenStore.seenIds(accountId: "acc-1", defaults: store).isEmpty)
    #expect(NotificationSeenStore.unreadIds(
        current: ["c"], accountId: "acc-2", defaults: store
    ) == ["c"])
}

@Test func markSeenIsIdempotentAndCumulative() throws {
    let suite = "fst.tests.notifications.\(UUID().uuidString)"
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }

    NotificationSeenStore.markSeen(
        ["a"], current: ["a", "b"], accountId: "acc-1", defaults: store
    )
    NotificationSeenStore.markSeen(
        ["a", "b"], current: ["a", "b"], accountId: "acc-1", defaults: store
    )
    let unread = NotificationSeenStore.unreadIds(
        current: ["a", "b", "c"], accountId: "acc-1", defaults: store
    )
    #expect(unread == ["c"])
}

@Test func markSeenKeepsEveryCurrentIdAcrossManyCycles() throws {
    let suite = "fst.tests.notifications.cycles.\(UUID().uuidString)"
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    let current = (0..<50).map { String(format: "current-%02d", $0) }
    let stale = (0..<250).map { String(format: "stale-%03d", $0) }
    store.set(["acc-1": stale], forKey: "fst.notifications.seen")

    for _ in 0..<100 {
        NotificationSeenStore.markSeen(
            current, current: current, accountId: "acc-1", defaults: store
        )
        #expect(NotificationSeenStore.unreadIds(
            current: current, accountId: "acc-1", defaults: store
        ).isEmpty)
    }
    #expect(NotificationSeenStore.seenIds(accountId: "acc-1", defaults: store) == Set(current))
}

@Test func markSeenPrunesAndSortsTheLoadedFeed() throws {
    let suite = "fst.tests.notifications.prune.\(UUID().uuidString)"
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    store.set(["acc-1": ["old-b", "old-a", "current-c"]], forKey: "fst.notifications.seen")

    NotificationSeenStore.markSeen(
        ["current-c", "current-a"],
        current: ["current-c", "current-b", "current-a"],
        accountId: "acc-1",
        defaults: store
    )

    let persisted = try #require(
        (store.dictionary(forKey: "fst.notifications.seen") as? [String: [String]])?["acc-1"]
    )
    #expect(persisted == ["current-a", "current-c"])
    #expect(!NotificationSeenStore.unreadIds(
        current: ["current-a", "current-c"], accountId: "acc-1", defaults: store
    ).contains("current-a"))
}

@Test func pruneRetainsOnlyCurrentSortedIds() throws {
    let suite = "fst.tests.notifications.prune-only.\(UUID().uuidString)"
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    store.set(["acc-1": ["z", "stale", "a"], "acc-2": ["untouched"]], forKey: "fst.notifications.seen")

    NotificationSeenStore.prune(
        current: ["z", "a"], accountId: "acc-1", defaults: store
    )

    let persisted = try #require(
        store.dictionary(forKey: "fst.notifications.seen") as? [String: [String]]
    )
    #expect(persisted["acc-1"] == ["a", "z"])
    #expect(persisted["acc-2"] == ["untouched"])
}
