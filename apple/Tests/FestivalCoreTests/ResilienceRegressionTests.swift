import Foundation
import Testing
@testable import FestivalCore

private let resilienceAccount = "195e93ef108143b2975ee46662d4d0e1"
private let resiliencePublication = Data("""
{"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
 "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
""".utf8)

private func resilienceEndpoints() -> [PublicEndpoint] {
    [
        .rivals(.all(accountId: resilienceAccount)),
        .playerBands(accountId: resilienceAccount, group: "all", page: 1, pageSize: 20),
        .playerBandsByType(accountId: resilienceAccount, bandType: "Band_Duets", combo: nil),
        .songBandLeaderboards(songId: "fixture-pulse", top: 10, accountId: resilienceAccount),
    ]
}

@Test func accountReadsRetainOnlyVerifiedSnapshotsAcrossScrapeFreeze() async throws {
    for endpoint in resilienceEndpoints() {
        let transport = FixtureTransport(results: [
            .success(HTTPResult(status: 200, data: resiliencePublication)),
            .success(HTTPResult(status: 200, data: Data("verified".utf8),
                                headers: ["X-FST-Publication-Id": "7"])),
            .success(HTTPResult(status: 503, data: Data(),
                                headers: [ServiceFreezeReason.header: "scrape"])),
            .failure(URLError(.notConnectedToInternet)),
            .success(HTTPResult(status: 503, data: Data(),
                                headers: [ServiceFreezeReason.header: "scrape"])),
        ])
        let client = try FestivalAPI(transport: transport)
        let initial = try await client.read(endpoint)
        let frozen = try await client.read(endpoint)
        #expect(frozen.data == initial.data)
        #expect(frozen.publicationId == 7)
        #expect(!frozen.isStale)
        await #expect(throws: URLError.self) { try await client.read(endpoint) }
        await client.purgeSnapshots(containing: resilienceAccount)
        await #expect(throws: FestivalAPIError.publicReadFrozen(reason: "scrape", retryAfter: nil)) {
            try await client.read(endpoint)
        }
    }
}

@Test(arguments: ["publication-commit", "publish"])
func commitFreezeRetriesExactlyOnceBeforeReturningContent(reason: String) async throws {
    let transport = FixtureTransport([
        HTTPResult(status: 200, data: resiliencePublication),
        HTTPResult(status: 503, data: Data(), headers: [ServiceFreezeReason.header: reason]),
        HTTPResult(status: 200, data: Data("ok".utf8), headers: ["X-FST-Publication-Id": "7"]),
    ])
    let client = try FestivalAPI(transport: transport)
    let result = try await client.read(.songs)
    #expect(result.data == Data("ok".utf8))
    #expect(await transport.recorded().count == 3)
}

@Test func repeatedCommitFreezeStopsAfterOneRetry() async throws {
    let frozen = HTTPResult(status: 503, data: Data(), headers: [
        ServiceFreezeReason.header: "publication-commit",
    ])
    let transport = FixtureTransport([
        HTTPResult(status: 200, data: resiliencePublication), frozen, frozen,
    ])
    let client = try FestivalAPI(transport: transport, fastRetryDelay: .zero)
    await #expect(throws: FestivalAPIError.publicReadFrozen(
        reason: "publication-commit", retryAfter: nil
    )) {
        try await client.read(.songs)
    }
    #expect(await transport.recorded().count == 3)
}

private actor HeldOperationalPathTransport: HTTPTransport {
    private var publicationReads = 0
    private var pending: CheckedContinuation<HTTPResult, Error>?
    private var waiter: CheckedContinuation<Void, Never>?

    func send(_ request: URLRequest) async throws -> HTTPResult {
        if request.url?.path == "/api/publication" {
            publicationReads += 1
            let id = publicationReads == 1 ? 7 : 8
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(id),"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            waiter?.resume()
            waiter = nil
        }
    }

    func waitForPath() async {
        if pending != nil { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func releasePath() {
        pending?.resume(returning: HTTPResult(status: 200, data: Data("path".utf8)))
        pending = nil
    }
}

@Test func operationalPathSurvivesConcurrentPublicationAdvance() async throws {
    let transport = HeldOperationalPathTransport()
    let client = try FestivalAPI(transport: transport)
    let task = Task {
        try await client.read(.path(songId: "fixture-pulse", instrument: .lead,
                                    difficulty: .expert, display: .image))
    }
    await transport.waitForPath()
    #expect(try await client.publication(force: true).publicationId == 8)
    await transport.releasePath()
    let result = try await task.value
    #expect(result.data == Data("path".utf8))
    #expect(result.publicationId == nil)
    #expect(result.observedPublicationId == 8)
}
