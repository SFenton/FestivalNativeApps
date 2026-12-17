import Foundation
import Testing
@testable import FestivalCore

@Test func syncHintParsesHelloAndClampsSpread() throws {
    let data = Data("""
    {
      "type": "sync_hello",
      "v": 1,
      "seq": 8,
      "publicationId": 44,
      "domains": {
        "songs": "epoch.7",
        "artwork": "epoch.9"
      },
      "spreadMs": 99999
    }
    """.utf8)
    let hint = try #require(SyncHint.parse(data))

    #expect(hint.seq == 8)
    #expect(hint.publicationId == 44)
    #expect(hint.positions["songs"]?.revision == 7)
    #expect(hint.spreadMs == 30_000)
    #expect(hint.isHello)
}

@Test func syncHintRejectsUnknownDomainsAndOversizedFrames() {
    let unknown = Data(#"{"type":"sync_changed","v":1,"seq":1,"domains":{"bad":"e.1"}}"#.utf8)
    let oversized = Data(count: URLSessionSyncHintSocket.maximumMessageSize + 1)

    #expect(SyncHint.parse(unknown) == nil)
    #expect(SyncHint.parse(oversized) == nil)
}

@Test func syncHintURLUsesWebSocketSchemeAndStrictPath() throws {
    let publicClient = try FestivalAPI(
        baseURL: URL(string: "https://example.test")!,
        transport: HintTransport()
    )
    let loopback = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:1234")!,
        transport: HintTransport()
    )

    #expect(try publicClient.syncHintsURL().absoluteString
        == "wss://example.test/api/sync/ws?v=1")
    #expect(try loopback.syncHintsURL().absoluteString
        == "ws://127.0.0.1:1234/api/sync/ws?v=1")
}

@Test func syncHintSocketHonorsRetryAfterHeaderOnBusyResponses() throws {
    let url = URL(string: "https://example.test/api/sync/ws?v=1")!
    let busy503 = try #require(HTTPURLResponse(
        url: url, statusCode: 503, httpVersion: "HTTP/1.1",
        headerFields: ["Retry-After": "17"]
    ))
    let busy429 = try #require(HTTPURLResponse(
        url: url, statusCode: 429, httpVersion: "HTTP/1.1",
        headerFields: ["Retry-After": "120"]
    ))
    let busyDefault = try #require(HTTPURLResponse(
        url: url, statusCode: 503, httpVersion: "HTTP/1.1",
        headerFields: nil
    ))
    let missing404 = try #require(HTTPURLResponse(
        url: url, statusCode: 404, httpVersion: "HTTP/1.1",
        headerFields: nil
    ))
    let error = URLError(.badServerResponse)

    if case let .busy(http) = URLSessionSyncHintSocket.classifyFailure(
        error: error, response: busy503
    ) {
        #expect(http.status == 503)
        #expect(http.retryAfter == 17)
    } else {
        Issue.record("Expected .busy for 503")
    }

    if case let .busy(http) = URLSessionSyncHintSocket.classifyFailure(
        error: error, response: busy429
    ) {
        #expect(http.status == 429)
        #expect(http.retryAfter == 120)
    } else {
        Issue.record("Expected .busy for 429")
    }

    if case let .busy(http) = URLSessionSyncHintSocket.classifyFailure(
        error: error, response: busyDefault
    ) {
        #expect(http.status == 503)
        #expect(http.retryAfter == 60)
    } else {
        Issue.record("Expected .busy with default 60s")
    }

    if case .unsupported = URLSessionSyncHintSocket.classifyFailure(
        error: error, response: missing404
    ) {
    } else {
        Issue.record("Expected .unsupported for 404")
    }
}

private struct HintTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        HTTPResult(status: 500, data: Data())
    }
}

