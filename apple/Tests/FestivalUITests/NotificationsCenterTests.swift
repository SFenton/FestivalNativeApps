import Foundation
import Testing
#if os(iOS)
import UIKit
#endif
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fixture transport

/// Keyless fixture whose notifications read can be held open, so a test can observe
/// the center while a revalidation is in flight.
private actor GatedNotificationsTransport: HTTPTransport {
    private let generation = 7
    private var gated = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var notificationRequests = 0
    var notificationsStatus = 200
    /// Adds an experimental (Weighted) rank-improvement row to the feed.
    var includesWeightedRank = false
    var rowCount = 1

    /// Hold subsequent notification reads until `open()`.
    func close() { gated = true }

    /// Let a later read return before the requests that are already held.
    func allowNewRequests() { gated = false }

    /// Release every held notification read.
    func open() {
        gated = false
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }

    /// Serve the notification feed with the given HTTP status from now on.
    ///
    /// - Parameter status: HTTP status for later `/notifications` reads.
    func setNotificationsStatus(_ status: Int) { notificationsStatus = status }

    /// Serve a Weighted rank-improvement row after the FC row from now on.
    func includeWeightedRank() { includesWeightedRank = true }

    /// Serve this many ordinary rows, keeping the first ID compatible with existing tests.
    ///
    /// - Parameter count: Number of ordinary notification rows.
    func setRowCount(_ count: Int) { rowCount = max(0, count) }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else {
            throw FestivalAPIError.invalidResponse
        }
        let headers = ["X-FST-Publication-Id": String(generation)]
        switch url.path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(generation),"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/songs":
            return HTTPResult(status: 200, data: Data("""
            {"count":1,"currentSeason":40,"songs":[
              {"songId":"fixture-song","title":"Fixture Anthem","artist":"The Fixtures",
               "album":null,"year":2024,"durationSeconds":180,"albumArt":null,
               "difficulty":null,"pathArtifactGenerationId":null}
            ]}
            """.utf8), headers: headers)
        case "/api/player/fixture-1/notifications":
            notificationRequests += 1
            let status = notificationsStatus
            let weightedRow = self.weightedRow
            if gated {
                await withCheckedContinuation { waiters.append($0) }
            }
            try Task.checkCancellation()
            guard status == 200 else {
                return HTTPResult(status: status, data: Data())
            }
            return HTTPResult(status: 200, data: Data("""
            {"generatedAt":"2024-01-05T00:00:00Z","expiresAfterHours":72,"sourceRunId":1,
             "sourceCompletedAt":"2024-01-05T00:00:00Z","notificationsGenerated":true,
             "items":[\(ordinaryRows)\(weightedRow)]}
            """.utf8), headers: headers)
        default:
            throw FestivalAPIError.httpStatus(404)
        }
    }

    private var weightedRow: String {
        guard includesWeightedRank else { return "" }
        return """
        ,{"eventId":3,"notificationGuid":"guid-541-weighted","accountId":"fixture-1",
          "eventKind":"player_weighted_rank_improved","instrument":"Solo_Bass",
          "oldRank":9,"newRank":4,
          "detectedAt":"2024-01-04T00:00:00Z","expiresAt":"2024-02-04T00:00:00Z"}
        """
    }

    private var ordinaryRows: String {
        (0..<rowCount).map { index in
            """
            {"eventId":\(index + 2),"notificationGuid":"guid-\(index + 2)","accountId":"fixture-1",
             "eventKind":"player_fc_achieved","songId":"fixture-song",
             "instrument":"Solo_Bass",
             "detectedAt":"2024-01-04T00:00:00Z","expiresAt":"2024-02-04T00:00:00Z"}
            """
        }.joined(separator: ",")
    }
}

/// Selected-profile session over the gated fixture.
@MainActor
private func gatedSession(_ transport: GatedNotificationsTransport) throws -> FestivalSession {
    let client = try FestivalAPI(baseURL: URL(string: "http://localhost")!, transport: transport)
    let defaults = try #require(UserDefaults(suiteName: "fst.tests.center.\(UUID().uuidString)"))
    defaults.set(
        Data(#"{"accountId":"fixture-1","displayName":"Fixture Player"}"#.utf8),
        forKey: SelectedPlayerIdentity.storageKey
    )
    return FestivalSession(factory: { client }, selectionStorage: defaults)
}

@MainActor
private func isolatedSeenDefaults() throws -> (UserDefaults, String) {
    let suite = "fst.tests.notifications-center.\(UUID().uuidString)"
    return (try #require(UserDefaults(suiteName: suite)), suite)
}

/// Thread-safe counters for notification callbacks that use `@Sendable` closures.
private final class NotificationChangeCounts: @unchecked Sendable {
    private let lock = NSLock()
    private var writes = 0
    private var observed = false

    func recordWrite() { lock.withLock { writes += 1 } }
    func writeCount() -> Int { lock.withLock { writes } }
    func recordObservation() { lock.withLock { observed = true } }
    func resetObservation() { lock.withLock { observed = false } }
    func observationFired() -> Bool { lock.withLock { observed } }
}

/// Yield until the transport has seen `count` notification reads.
private func waitForNotificationRequests(
    _ transport: GatedNotificationsTransport, count: Int
) async {
    for _ in 0..<2_000 where await transport.notificationRequests < count {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

// MARK: - NotificationsCenter

/// Reopening the sheet revalidates the same account's feed without regressing the
/// loaded rows to a spinner; a cancelled revalidation keeps them too.
@MainActor
@Test func notificationsCenterKeepsLoadedRowsWhileRevalidating() async throws {
    let transport = GatedNotificationsTransport()
    let session = try gatedSession(transport)
    let center = session.notificationsCenter

    await center.refresh(session: session)
    #expect(center.state == .loaded)
    #expect(center.notifications.map(\.id) == ["guid-2"])

    await transport.close()
    let revalidation = Task { await center.refresh(session: session) }
    await waitForNotificationRequests(transport, count: 2)
    #expect(center.state == .loaded)
    #expect(center.notifications.map(\.id) == ["guid-2"])
    await transport.open()
    await revalidation.value
    #expect(center.state == .loaded)

    await transport.close()
    let cancelled = Task { await center.refresh(session: session) }
    await waitForNotificationRequests(transport, count: 3)
    cancelled.cancel()
    await transport.open()
    await cancelled.value
    #expect(center.state == .loaded)
    #expect(center.notifications.map(\.id) == ["guid-2"])
}

/// A first load shows the loading state, a failed revalidation reports the failure,
/// and deselecting the profile clears the rows.
@MainActor
@Test func notificationsCenterLoadsFailsAndClearsOnDeselection() async throws {
    let transport = GatedNotificationsTransport()
    let session = try gatedSession(transport)
    let center = session.notificationsCenter

    await transport.close()
    let first = Task { await center.refresh(session: session) }
    await waitForNotificationRequests(transport, count: 1)
    #expect(center.state == .loading)
    #expect(center.notifications.isEmpty)
    await transport.open()
    await first.value
    #expect(center.state == .loaded)

    await transport.setNotificationsStatus(503)
    await center.refresh(session: session)
    guard case .failed = center.state else {
        Issue.record("Expected a failed revalidation, got \(center.state)")
        return
    }

    session.deselectPlayer()
    await center.refresh(session: session)
    #expect(center.state == .idle)
    #expect(center.notifications.isEmpty)
    #expect(center.unreadCount == 0)
}

/// Selection alignment is synchronous and shields chrome from a previous account.
@MainActor
@Test func notificationsCenterPreparesSelectionSynchronously() async throws {
    let transport = GatedNotificationsTransport()
    await transport.setRowCount(3)
    let session = try gatedSession(transport)
    let (defaults, suite) = try isolatedSeenDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let center = NotificationsCenter(seenDefaults: defaults)
    let a = try #require(session.selectedPlayer)
    let b = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: "fixture-2", displayName: "Second"))

    #expect(center.accountId == nil)
    #expect(center.unreadBadgeCount(forAccount: nil) == 0)
    center.prepareForSelection(a)
    #expect(center.accountId == a.accountId)
    #expect(center.state == .loading)
    #expect(center.unreadCount == 0)
    #expect(center.isGenerated)
    await center.refresh(session: session)
    #expect(center.state == .loaded)
    #expect(center.unreadBadgeCount(forAccount: a.accountId) == 3)
    #expect(center.unreadBadgeCount(forAccount: b.accountId) == 0)

    center.prepareForSelection(a)
    #expect(center.state == .loaded)
    #expect(center.unreadBadgeCount(forAccount: a.accountId) == 3)
    await transport.close()
    let revalidation = Task { await center.refresh(session: session) }
    await waitForNotificationRequests(transport, count: 2)
    #expect(center.state == .loaded)
    #expect(center.unreadCount == 3)
    await transport.open()
    await revalidation.value

    center.prepareForSelection(b)
    #expect(center.accountId == b.accountId)
    #expect(center.state == .loading)
    #expect(center.notifications.isEmpty)
    #expect(center.unreadCount == 0)
    #expect(center.unreadBadgeCount(forAccount: a.accountId) == 0)
    #expect(center.unreadBadgeCount(forAccount: b.accountId) == 0)
    #expect(center.unreadBadgeCount(forAccount: nil) == 0)
    center.prepareForSelection(nil)
    #expect(center.accountId == nil)
    #expect(center.state == .idle)
    #expect(center.unreadCount == 0)
    #expect(center.isGenerated)
    center.prepareForSelection(nil)
    #expect(center.state == .idle)
    center.prepareForSelection(a)
    await center.refresh(session: session)
    #expect(center.unreadCount == 3)
    center.prepareForSelection(nil)
    #expect(center.state == .idle)
    #expect(center.notifications.isEmpty)
    #expect(center.unreadCount == 0)
}

/// An outstanding read no longer owns the feed after its selected profile is cleared.
@MainActor
@Test(arguments: [200, 503])
func notificationsCenterIgnoresAReadThatFinishesAfterDeselection(status: Int) async throws {
    let transport = GatedNotificationsTransport()
    let session = try gatedSession(transport)
    let center = session.notificationsCenter
    await transport.setNotificationsStatus(status)
    await transport.close()
    let pending = Task { await center.refresh(session: session) }
    await waitForNotificationRequests(transport, count: 1)
    #expect(center.state == .loading)

    session.deselectPlayer()
    await transport.open()
    await pending.value
    #expect(center.state == .loading)
    #expect(center.notifications.isEmpty)

    await center.refresh(session: session)
    #expect(center.state == .idle)
    #expect(center.notifications.isEmpty)
    #expect(center.unreadCount == 0)
}

/// The shell and sheet can revalidate concurrently; only the newest request wins.
@MainActor
@Test(arguments: [200, 503])
func notificationsCenterKeepsNewerFeedWhenEarlierReadFinishes(status: Int) async throws {
    let transport = GatedNotificationsTransport()
    let session = try gatedSession(transport)
    let center = session.notificationsCenter
    center.setExperimentalRanks(true)
    await transport.setNotificationsStatus(status)
    await transport.close()
    let earlier = Task { await center.refresh(session: session) }
    await waitForNotificationRequests(transport, count: 1)

    await transport.setNotificationsStatus(200)
    await transport.includeWeightedRank()
    await transport.allowNewRequests()
    await center.refresh(session: session)
    await transport.open()
    await earlier.value
    #expect(center.state == .loaded)
    #expect(center.notifications.map(\.id) == ["guid-2", "guid-541-weighted"])
    #expect(center.unreadIds.contains("guid-541-weighted"))
}

/// Settings › Experimental Ranks gates rank notifications like the web's
/// `projectExperimentalRankNotification` (issue #541): off hides the Weighted rank row
/// and its unread badge; on shows it without another read; off again hides it.
@MainActor
@Test func notificationsCenterFollowsExperimentalRanksSwitch() async throws {
    let transport = GatedNotificationsTransport()
    await transport.includeWeightedRank()
    let session = try gatedSession(transport)
    let center = session.notificationsCenter
    center.setExperimentalRanks(false)

    await center.refresh(session: session)
    #expect(center.notifications.map(\.id) == ["guid-2"])
    #expect(!center.unreadIds.contains("guid-541-weighted"))

    center.setExperimentalRanks(true)
    #expect(center.notifications.map(\.id) == ["guid-2", "guid-541-weighted"])
    #expect(center.unreadIds.contains("guid-541-weighted"))
    #expect(await transport.notificationRequests == 1)

    center.setExperimentalRanks(false)
    #expect(center.notifications.map(\.id) == ["guid-2"])
    #expect(!center.unreadIds.contains("guid-541-weighted"))
}

/// Clearing a long-lived feed never resurrects a current row after reopen,
/// including a second close that did not change the scroll position.
@MainActor
@Test func notificationsCenterKeepsSeenRowsReadAfterRepeatedDismissals() async throws {
    let transport = GatedNotificationsTransport()
    let session = try gatedSession(transport)
    let (defaults, suite) = try isolatedSeenDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(
        ["fixture-1": (0..<260).map { "stale-\($0)" }],
        forKey: "fst.notifications.seen"
    )
    let center = NotificationsCenter(seenDefaults: defaults)

    await center.refresh(session: session)
    #expect(center.unreadCount == 1)
    center.markSeen(center.notifications.map(\.id))
    #expect(center.unreadCount == 0)

    for _ in 0..<5 {
        await center.refresh(session: session)
        #expect(center.unreadCount == 0)
        center.markSeen(center.notifications.map(\.id))
        #expect(center.unreadCount == 0)
    }
}

/// The seen state follows the raw loaded feed, so hiding an Experimental Rank
/// row cannot make it unread when the setting is enabled again.
@MainActor
@Test func notificationsCenterDoesNotResurrectSeenExperimentalRows() async throws {
    let transport = GatedNotificationsTransport()
    await transport.includeWeightedRank()
    let session = try gatedSession(transport)
    let (defaults, suite) = try isolatedSeenDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    let center = NotificationsCenter(seenDefaults: defaults)
    center.setExperimentalRanks(true)

    await center.refresh(session: session)
    #expect(center.notifications.map(\.id) == ["guid-2", "guid-541-weighted"])
    center.markSeen(center.notifications.map(\.id))
    #expect(center.unreadCount == 0)

    center.setExperimentalRanks(false)
    #expect(center.unreadCount == 0)
    center.setExperimentalRanks(true)
    #expect(center.notifications.map(\.id) == ["guid-2", "guid-541-weighted"])
    #expect(center.unreadCount == 0)
}

/// A failed revalidation is not an authoritative feed and must not prune its
/// predecessor's seen state.
@MainActor
@Test func notificationsCenterSkipsPruneWhileFeedIsNotLoaded() async throws {
    let transport = GatedNotificationsTransport()
    await transport.setNotificationsStatus(503)
    let session = try gatedSession(transport)
    let (defaults, suite) = try isolatedSeenDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(["fixture-1": ["old-seen"]], forKey: "fst.notifications.seen")
    let center = NotificationsCenter(seenDefaults: defaults)

    await center.refresh(session: session)
    guard case .failed = center.state else {
        Issue.record("Expected a failed load, got \(center.state)")
        return
    }
    #expect(NotificationSeenStore.seenIds(
        accountId: "fixture-1", defaults: defaults
    ) == ["old-seen"])
}

/// Notifications fetched online are written through so they remain available offline
/// even before a service-side `p.notifications` subject pack has synced.
@MainActor
@Test func notificationsCenterServesWriteThroughCacheOffline() async throws {
    let transport = GatedNotificationsTransport()
    let session = try gatedSession(transport)
    let (defaults, suite) = try isolatedSeenDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let onlineCenter = NotificationsCenter(seenDefaults: defaults)
    await onlineCenter.refresh(session: session)
    #expect(onlineCenter.notifications.map(\.id) == ["guid-2"])

    await transport.setNotificationsStatus(503)
    session.dataRouter.updateConnectivity(.offline)
    let offlineCenter = NotificationsCenter(seenDefaults: defaults)
    await offlineCenter.refresh(session: session)
    #expect(offlineCenter.notifications.map(\.id) == ["guid-2"])
    #expect(offlineCenter.state == .loaded)
}

/// Repeated writes to an already-seen ID neither publish Observation nor touch defaults.
@MainActor
@Suite("Notification center seen-state")
struct NotificationsCenterSeenTests {
    @Test("Repeated IDs neither publish nor write")
    func notificationsCenterIgnoresAlreadySeenIDs() async throws {
        let transport = GatedNotificationsTransport()
        let session = try gatedSession(transport)
        let (defaults, suite) = try isolatedSeenDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = NotificationsCenter(seenDefaults: defaults)

        await center.refresh(session: session)
        let changes = NotificationChangeCounts()
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: .main
        ) { _ in changes.recordWrite() }
        defer { NotificationCenter.default.removeObserver(observer) }

        withObservationTracking {
            _ = center.unreadIds
        } onChange: {
            changes.recordObservation()
        }
        center.markSeen(["guid-2"])
        #expect(center.unreadCount == 0)
        try await Task.sleep(for: .milliseconds(20))
        #expect(changes.observationFired())
        let writes = changes.writeCount()

        changes.resetObservation()
        withObservationTracking {
            _ = center.unreadIds
        } onChange: {
            changes.recordObservation()
        }
        center.markSeen(["guid-2"])
        try await Task.sleep(for: .milliseconds(20))
        #expect(!changes.observationFired())
        #expect(changes.writeCount() == writes)
    }

    #if os(iOS)
    /// The UIKit sheet collects initial and scrolled rows without changing the badge until idle.
    @Test("UIKit flushes observed rows at scroll idle")
    func notificationsSheetFlushesObservedRowsAtIdle() async throws {
        let transport = GatedNotificationsTransport()
        await transport.setRowCount(24)
        let session = try gatedSession(transport)
        let center = session.notificationsCenter
        await center.refresh(session: session)
        #expect(center.unreadCount == 24)

        let controller = UKNotificationsViewController(session: session) { _, _ in }
        let navigation = UINavigationController(rootViewController: controller)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 520))
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        controller.view.layoutIfNeeded()
        controller.viewDidAppear(false)
        try await Task.sleep(for: .milliseconds(50))
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        controller.collectObservedRowsForTesting()

        let initiallyObserved = controller.pendingSeenForTesting
        #expect(!initiallyObserved.isEmpty)
        #expect(initiallyObserved.count < 24)
        #expect(center.unreadCount == 24)
        let originalItems = controller.renderedItemIDsForTesting
        controller.flushPendingSeenForTesting()
        #expect(center.unreadCount == 24 - initiallyObserved.count)
        #expect(controller.renderedItemIDsForTesting == originalItems)

        let collection = try #require(controller.ukModalScrollView as? UICollectionView)
        collection.setContentOffset(
            CGPoint(x: 0, y: collection.contentOffset.y + collection.bounds.height), animated: false
        )
        collection.layoutIfNeeded()
        controller.collectObservedRowsForTesting()
        let afterScroll = controller.pendingSeenForTesting
        #expect(afterScroll.count > 0)
        #expect(center.unreadCount == 24 - initiallyObserved.count)
        controller.flushPendingSeenForTesting()
        #expect(center.unreadCount == 24 - initiallyObserved.union(afterScroll).count)
    }
    #endif
}
