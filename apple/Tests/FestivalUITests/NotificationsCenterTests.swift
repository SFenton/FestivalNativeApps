import Foundation
import Testing
#if os(iOS)
import UIKit
#endif
@testable import FestivalCore
@testable import FestivalUI

@MainActor
@Suite("Notification center store install", .serialized)
struct NotificationsCenterStoreInstallTests {
    private struct Fixture {
        let selection: UserDefaults
        let selectionName: String
        let seen: UserDefaults
        let seenName: String
        let session: FestivalSession

        func remove() {
            selection.removePersistentDomain(forName: selectionName)
            seen.removePersistentDomain(forName: seenName)
            #expect(selection.persistentDomain(forName: selectionName)?.isEmpty != false)
            #expect(seen.persistentDomain(forName: seenName)?.isEmpty != false)
        }
    }

    private func fixture() throws -> Fixture {
        let selectionName = "fst.tests.st.\(UUID().uuidString)"
        let seenName = "fst.tests.st.\(UUID().uuidString)"
        let selection = try #require(UserDefaults(suiteName: selectionName))
        let seen = try #require(UserDefaults(suiteName: seenName))
        selection.set(Data(#"{"accountId":"fixture-1","displayName":"Fixture Player"}"#.utf8),
                      forKey: SelectedPlayerIdentity.storageKey)
        let transport = GatedNotificationsTransport()
        let client = try FestivalAPI(baseURL: #require(URL(string: "http://localhost")), transport: transport)
        let session = FestivalSession(factory: { client }, selectionStorage: selection, artworkSettingsStorage: selection)
        return Fixture(selection: selection, selectionName: selectionName, seen: seen, seenName: seenName, session: session)
    }

    @Test func stInstallNotificationsCenterKeepsFirstInstalledIdentity() throws {
        let f = try fixture()
        defer { f.remove() }
        let first = NotificationsCenter(seenDefaults: f.seen)
        let second = NotificationsCenter(seenDefaults: f.seen)
        #expect(f.session.installNotificationsCenter(first))
        #expect(f.session.notificationsCenter === first)
        #expect(!f.session.installNotificationsCenter(second))
        #expect(f.session.notificationsCenter === first)
    }

    @Test func stInstalledNotificationsCentersAreIndependentPerSession() throws {
        let a = try fixture()
        defer { a.remove() }
        let b = try fixture()
        defer { b.remove() }
        let first = NotificationsCenter(seenDefaults: a.seen)
        let second = NotificationsCenter(seenDefaults: b.seen)
        #expect(a.session.installNotificationsCenter(first))
        #expect(b.session.installNotificationsCenter(second))
        #expect(a.session.notificationsCenter === first)
        #expect(b.session.notificationsCenter === second)
        #expect(first !== second)
    }

    @Test func stInstalledNotificationsCenterLoadsFixtureRowsIndependentOfRanks() async throws {
        let f = try fixture()
        defer { f.remove() }
        let center = NotificationsCenter(seenDefaults: f.seen)
        try #require(f.session.installNotificationsCenter(center))
        center.setExperimentalRanks(false)
        await center.refresh(session: f.session)
        try #require(center.state == .loaded)
        let ids = Set(center.notifications.map(\.id))
        try #require(!ids.isEmpty)
        center.setExperimentalRanks(true)
        #expect(Set(center.notifications.map(\.id)) == ids)
        // NC-1 initialization is covered by its separately pinned receipt.
    }

    @Test func stInstalledNotificationsCenterPersistsSeenOnlyInItsSuite() async throws {
        let f = try fixture()
        defer { f.remove() }
        let center = NotificationsCenter(seenDefaults: f.seen)
        try #require(f.session.installNotificationsCenter(center))
        center.setExperimentalRanks(false)
        await center.refresh(session: f.session)
        try #require(center.state == .loaded)
        let id = try #require(center.notifications.first?.id)
        center.markSeen([id])
        let readback = try #require(UserDefaults(suiteName: f.seenName))
        #expect(NotificationSeenStore.seenIds(accountId: "fixture-1", defaults: readback).contains(id))
    }

    @Test func stNeverInstalledNotificationsSuiteStaysEmpty() throws {
        let f = try fixture()
        defer { f.remove() }
        let otherName = "fst.tests.st.\(UUID().uuidString)"
        let other = try #require(UserDefaults(suiteName: otherName))
        defer {
            other.removePersistentDomain(forName: otherName)
            #expect(other.persistentDomain(forName: otherName)?.isEmpty != false)
        }
        let center = NotificationsCenter(seenDefaults: f.seen)
        let candidate = NotificationsCenter(seenDefaults: other)
        try #require(f.session.installNotificationsCenter(center))
        #expect(f.session.notificationsCenter !== candidate)
        #expect(NotificationSeenStore.seenIds(accountId: "fixture-1", defaults: other).isEmpty)
        #expect(other.persistentDomain(forName: otherName)?.isEmpty != false)
    }
}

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

/// Records reads on a caller-owned suite without using process-global state.
private final class RecordingNotificationDefaults: UserDefaults {
    private let readLock = NSLock()
    private var objectReads = 0
    private var boolReads = 0

    override func object(forKey defaultName: String) -> Any? {
        readLock.withLock { objectReads += 1 }
        return super.object(forKey: defaultName)
    }

    override func bool(forKey defaultName: String) -> Bool {
        readLock.withLock { boolReads += 1 }
        return super.bool(forKey: defaultName)
    }

    func resetReads() {
        readLock.withLock {
            objectReads = 0
            boolReads = 0
        }
    }

    func readCounts() -> (object: Int, bool: Int) {
        readLock.withLock { (objectReads, boolReads) }
    }
}

/// Construction ignores saved preferences until the caller explicitly pushes a value.
@MainActor
@Test func notificationsCenterStartsWithConstantRanksWithoutReadingDefaults() throws {
    let suite = "fst.tests.notifications-center.ranks.\(UUID().uuidString)"
    let defaults = try #require(RecordingNotificationDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: ExperimentalRanks.storageKey)
    #expect(defaults.bool(forKey: ExperimentalRanks.storageKey))
    defaults.resetReads()

    let center = NotificationsCenter(seenDefaults: defaults)
    #expect(center.experimentalRanks == ExperimentalRanks.defaultValue)
    #expect(!center.experimentalRanks)
    #expect(defaults.readCounts().object == 0)
    #expect(defaults.readCounts().bool == 0)

    center.setExperimentalRanks(true)
    #expect(center.experimentalRanks)
    #expect(defaults.readCounts().object == 0)
    #expect(defaults.readCounts().bool == 0)
}

/// Guards the default-store path that an injected-suite spy cannot observe.
@Test func notificationsCenterConstructionContainsNoDefaultsReads() throws {
    let sourceURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/FestivalUI/App/FestivalSession+Notifications.swift")
    let source = try String(contentsOf: sourceURL, encoding: .utf8)
    let declaration = try #require(source.range(of: "private(set) var experimentalRanks"))
    let declarationEnd = try #require(source[declaration.lowerBound...].firstIndex(of: "\n"))
    let declarationLine = source[declaration.lowerBound..<declarationEnd]
        .trimmingCharacters(in: .whitespaces)
    #expect(declarationLine == "private(set) var experimentalRanks = ExperimentalRanks.defaultValue")

    let signature = try #require(source.range(of: "init(seenDefaults: UserDefaults = .standard) {"))
    let end = try #require(source[signature.upperBound...].range(of: "\n    }"))
    let body = source[signature.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(body == "self.seenDefaults = seenDefaults")
}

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
