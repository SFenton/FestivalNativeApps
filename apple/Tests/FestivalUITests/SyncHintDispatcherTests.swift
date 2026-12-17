import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

private actor HintDispatcherTransport: HTTPTransport {
    private(set) var requests = 0

    func send(_ request: URLRequest) async throws -> HTTPResult {
        requests += 1
        return HTTPResult(
            status: 200,
            data: Data("""
            {
              "contractVersion": 1,
              "publicationId": 8,
              "publishedScrapeId": 4,
              "readyForPinning": true,
              "pinningEnabled": true,
              "unreadySurfaces": []
            }
            """.utf8),
            headers: ["Content-Type": "application/json"]
        )
    }

    func readCount() -> Int { requests }
}

@Test @MainActor func syncHelloRefreshesPublicationUnconditionally() async throws {
    let transport = HintDispatcherTransport()
    let session = FestivalSession(factory: {
        try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!, transport: transport)
    })
    let hint = SyncHint(
        seq: 1, publicationId: 8, positions: [:], spreadMs: 0, isHello: true
    )

    await SyncHintDispatcher(session: session).dispatch(hint)

    #expect(await transport.readCount() == 1)
    #expect(session.publicationId == 8)
}

@Test @MainActor func artworkHintSkipsRefreshWhenSavedArtworkPositionIsCurrent() async throws {
    let transport = HintDispatcherTransport()
    let session = FestivalSession(factory: {
        try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!, transport: transport)
    })
    let domain = SyncArtworkDomain(
        status: .ready, totalCount: 0, readyCount: 0, reset: true,
        items: [], removed: [], position: "epoch.5"
    )
    await session.applySyncDomain(domain, cursor: "s1.cur", etag: "\"e\"")
    #expect(await session.syncSnapshot().position == "epoch.5")

    let hint = SyncHint(
        seq: 2,
        publicationId: 8,
        positions: ["artwork": try SyncPosition(rawValue: "epoch.5")],
        spreadMs: 0,
        isHello: false
    )
    session.artworkSyncEngine.hint(hint, spreadMs: 0)
    try? await Task.sleep(for: .milliseconds(100))

    #expect(await transport.readCount() == 0)
}

