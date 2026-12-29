import Testing
import Foundation
@testable import FestivalCore
@testable import FestivalUI

private final class CountingUnsupportedHintSocket: SyncHintSocket, @unchecked Sendable {
    private let lock = NSLock()
    private var connections = 0

    func connect(
        to url: URL
    ) -> AsyncThrowingStream<SyncHintSocketEvent, any Error> {
        lock.lock()
        connections += 1
        lock.unlock()
        return AsyncThrowingStream { continuation in
            continuation.yield(.unsupported)
            continuation.finish()
        }
    }

    func count() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return connections
    }
}

private final class HeldPublicationSocket: PublicationLiveSocket, @unchecked Sendable {
    private let lock = NSLock()
    private var connections = 0

    func connect(
        to url: URL
    ) -> AsyncThrowingStream<PublicationSocketEvent, any Error> {
        lock.lock()
        connections += 1
        lock.unlock()
        return AsyncThrowingStream { _ in }
    }

    func count() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return connections
    }
}

private struct LivePublicationTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        HTTPResult(status: 200, data: Data("""
        {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
         "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
        """.utf8))
    }
}

@Test func syncHintReconnectUsesFullJitterAndExplicitReset() {
    var backoff = SyncHintReconnectBackoff()
    #expect(backoff.next(randomUnit: 0) == .seconds(0.25))
    #expect(backoff.next(randomUnit: 0) == .seconds(1))
    #expect(backoff.next(randomUnit: 1) == .seconds(4))
    backoff.reset()
    #expect(backoff.next(randomUnit: 1) == .seconds(3))
}

@Test func liveConnectionRequiresExplicitLoopbackHintOptIn() {
    #expect(!PublicationLiveConnection.isEnabled(environment: [
        "FST_API_BASE_URL": "http://127.0.0.1:8765"
    ]))
    #expect(PublicationLiveConnection.isEnabled(environment: [
        "FST_API_BASE_URL": "http://127.0.0.1:8765",
        "FST_LIVE_SYNC_HINTS": "1",
    ]))
}

@Test @MainActor
func liveConnectionRemembersUnsupportedSyncHintsAcrossForegroundCycles() async throws {
    let hints = CountingUnsupportedHintSocket()
    let legacy = HeldPublicationSocket()
    let connection = PublicationLiveConnection(
        socket: hints,
        legacySocket: legacy,
        sleep: { try await Task.sleep(for: $0) },
        randomUnit: { 0 }
    )
    let client = try FestivalAPI(
        baseURL: URL(string: "https://fixtures.invalid")!,
        transport: LivePublicationTransport()
    )
    let session = FestivalSession(factory: { client }, liveConnection: connection)
    let token = UUID()
    connection.acquire(token, session: session)
    // Wait until the legacy fallback opens so we know `.unsupported` was processed.
    for _ in 0..<500 {
        if hints.count() > 0 && legacy.count() > 0 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    // One try for each hint version (v2, then v1) before the legacy socket.
    #expect(hints.count() == 2)
    #expect(legacy.count() >= 1)
    connection.release(token)

    let legacyBefore = legacy.count()
    let second = UUID()
    connection.acquire(second, session: session)
    // Reaching the legacy socket again proves the second cycle made its choice.
    for _ in 0..<500 where legacy.count() == legacyBefore {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(legacy.count() > legacyBefore)
    #expect(hints.count() == 2, "both unsupported versions are remembered")
    connection.release(second)
}

