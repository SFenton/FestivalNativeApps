import Foundation
import Testing
@testable import FestivalCore

private let committedReadPublication = Data("""
{"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
 "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
""".utf8)

@Test func publicationScopedRoutesUseTheSharedKeylessSnapshotPolicy() {
    let routes: [PublicEndpoint] = [
        .songs,
        .shop,
        .bandRankHistory(
            bandType: "Band_Duets", teamKey: "fixture-rank-1:fixture-rank-2",
            combo: nil, days: 30
        ),
        .bandSongExtremes(
            bandType: "Band_Duets", teamKey: "fixture-rank-1:fixture-rank-2",
            combo: nil, limit: 5
        ),
        .bandSongRows(
            bandType: "Band_Duets", teamKey: "fixture-rank-1:fixture-rank-2", combo: nil
        ),
        .songBandLeaderboard(
            songId: "fixture-pulse", bandType: "Band_Duets", top: 25,
            offset: 0, combo: nil, accountId: "fixture-player-1"
        ),
        .playerBandsByType(
            accountId: "fixture-player-1", bandType: "Band_Duets", combo: nil
        ),
        .rivals(.all(accountId: "fixture-player-1")),
    ]

    for route in routes {
        #expect(route.readClass == .publication)
        #expect(route.allowsSnapshotCache)
    }
    #expect(!PublicEndpoint.player(accountId: "fixture-player-1").allowsSnapshotCache)
    #expect(!PublicEndpoint.playerHistory(accountId: "fixture-player-1")
        .allowsSnapshotCache)
}

@Test func committedRivalsResponseDuringFreezeIsNormalContent() async throws {
    let transport = FixtureTransport([
        HTTPResult(status: 200, data: committedReadPublication),
        HTTPResult(
            status: 200,
            data: Data(#"{"accountId":"fixture-player-1","songs":[],"rivals":{}}"#.utf8),
            headers: [
                "X-FST-Publication-Id": "7",
                ServiceFreezeReason.header: "scrape",
            ]
        ),
    ])
    let client = try FestivalAPI(transport: transport)

    let payload = try await client.read(.rivals(.all(accountId: "fixture-player-1")))

    #expect(payload.httpStatus == 200)
    #expect(payload.publicationId == 7)
    #expect(!payload.isStale)
    let request = try #require(await transport.recorded().last)
    #expect(request.value(forHTTPHeaderField: "X-FST-Publication-Id") == "7")
    #expect(request.value(forHTTPHeaderField: "X-API-Key") == nil)
    #expect(request.allHTTPHeaderFields?.keys.contains {
        $0.lowercased().hasPrefix("x-fst-selected-")
    } != true)
}

@Test func pathReadsRemainOperationalAndDoNotSendAMutablePublicationPin() async throws {
    let transport = FixtureTransport([
        HTTPResult(status: 200, data: committedReadPublication),
        HTTPResult(
            status: 200,
            data: Data([137, 80, 78, 71]),
            headers: [ServiceFreezeReason.header: "scrape"]
        ),
    ])
    let client = try FestivalAPI(transport: transport)
    let endpoint = PublicEndpoint.path(
        songId: "fixture-pulse", instrument: .lead, difficulty: .expert,
        display: .image, generationId: "path-generation-7"
    )

    let payload = try await client.read(endpoint)

    #expect(endpoint.readClass == .operational)
    #expect(!endpoint.allowsSnapshotCache)
    #expect(payload.publicationId == nil)
    let request = try #require(await transport.recorded().last)
    #expect(request.url?.query == "generationId=path-generation-7")
    #expect(request.value(forHTTPHeaderField: "X-FST-Publication-Id") == nil)
}

@Test func unpublishedProfile202RemainsDistinctFromFrozenAndMissingReads() async throws {
    let transport = FixtureTransport([
        HTTPResult(status: 200, data: committedReadPublication),
        HTTPResult(
            status: 202,
            data: Data(#"{"status":"syncing","accountId":"fixture-player-1"}"#.utf8)
        ),
    ])
    let client = try FestivalAPI(transport: transport)

    let payload = try await client.read(.player(accountId: "fixture-player-1"))

    #expect(payload.httpStatus == 202)
    #expect(payload.publicationId == nil)
    #expect(!payload.isStale)
}
