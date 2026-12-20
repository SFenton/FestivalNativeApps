import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

/// Answers rival detail with a publish-freeze 503 and `/rivals/all` from a script,
/// recording every request so the tests can check the wire shape (#95).
private actor FrozenRivalDetailTransport: HTTPTransport {
    private let rivalsAll: HTTPResult
    private(set) var requests: [URL] = []

    init(rivalsAll: HTTPResult) { self.rivalsAll = rivalsAll }

    /// Route one keyless public GET.
    ///
    /// - Parameter request: The client's request.
    /// - Returns: Publication, `/rivals/all`, or a 503 for everything else.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url else { return HTTPResult(status: 400, data: Data()) }
        requests.append(url)
        switch url.path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/player/player1/rivals/all":
            return rivalsAll.status == 200
                ? HTTPResult(
                    status: 200, data: rivalsAll.data,
                    headers: ["X-FST-Publication-Id": "7"]
                )
                : rivalsAll
        case let path where path.hasPrefix("/api/player/player1/rivals/"):
            return HTTPResult(
                status: 503, data: Data(),
                headers: ["Retry-After": "30", ServiceFreezeReason.header: "post-process"]
            )
        case let path where path.hasPrefix("/api/player/player1/leaderboard-rivals/"):
            return HTTPResult(
                status: 503, data: Data(),
                headers: ["Retry-After": "30", ServiceFreezeReason.header: "publish"]
            )
        default:
            return HTTPResult(status: 503, data: Data())
        }
    }
}

/// A session with `player1` selected over the scripted transport.
@MainActor
private func frozenSession(
    _ transport: FrozenRivalDetailTransport
) throws -> (session: FestivalSession, storage: UserDefaults, suite: String) {
    let client = try FestivalAPI(transport: transport)
    let suite = "fst.tests.rival-fallback.\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suite))
    let identity = ["accountId": "player1", "displayName": "Player"]
    storage.set(try JSONSerialization.data(withJSONObject: identity), forKey: SelectedPlayerIdentity.storageKey)
    return (FestivalSession(factory: { client }, selectionStorage: storage), storage, suite)
}

/// A `/rivals/all` body whose rival has one Lead and one Pro Lead sample.
private let rivalsAllBody = Data("""
{"accountId":"player1","songs":["s0","s1"],"combos":[{"combo":"03","above":[
 {"accountId":"rival9","displayName":"Rival Nine","direction":"above","sharedSongCount":2,
  "aheadCount":1,"behindCount":1,"rivalScore":1.0,"samples":[
   {"s":0,"i":"Solo_Guitar","ur":10,"rr":4,"us":900,"rs":950},
   {"s":1,"i":"Solo_PeripheralGuitar","ur":3,"rr":8,"us":800,"rs":700}]}],"below":[]}]}
""".utf8)

@MainActor
@Test func frozenRivalDetailFallsBackToRivalsAllWithWebScope() async throws {
    let transport = FrozenRivalDetailTransport(rivalsAll: HTTPResult(status: 200, data: rivalsAllBody))
    let (session, storage, suite) = try frozenSession(transport)
    defer { storage.removePersistentDomain(forName: suite) }

    let detail = try await session.rivalDetail(
        forScope: RivalDetailScopes.hubScope(visible: [.lead, .bass]), rivalId: "rival9",
        visibleInstruments: [.lead, .bass]
    )
    #expect(detail.source == RivalDetailFallback.source)
    #expect(detail.songs.map(\.songId) == ["s0"])
    #expect(detail.songs.first?.rankDelta == -6)
    #expect(detail.rival.displayName == "Rival Nine")

    let detailURL = try #require(await transport.requests.first { $0.path.hasSuffix("/rival9") })
    #expect(detailURL.path == "/api/player/player1/rivals/03/rival9")
    #expect(detailURL.query == "limit=0&sort=closest")
}

@MainActor
@Test func frozenFindRivalDetailAsksForEverySettingsScopeWithLiveFallback() async throws {
    let transport = FrozenRivalDetailTransport(rivalsAll: HTTPResult(status: 200, data: rivalsAllBody))
    let (session, storage, suite) = try frozenSession(transport)
    defer { storage.removePersistentDomain(forName: suite) }

    let detail = try await session.rivalDetail(
        forScope: nil, rivalId: "rival9", visibleInstruments: [.lead, .bass, .proLead, .proBass]
    )
    #expect(Set(detail.songs.map(\.songId)) == ["s0", "s1"])
    let detailURLs = await transport.requests.filter { $0.path.hasSuffix("/rival9") }
    #expect(detailURLs.map(\.path) == [
        "/api/player/player1/rivals/03/rival9", "/api/player/player1/rivals/30/rival9",
    ])
    #expect(detailURLs.allSatisfy { $0.query == "limit=0&sort=closest&allowLiveFallback=true" })
}

@MainActor
@Test func frozenRivalDetailKeepsTheRetryErrorWhenRivalsAllHasNoSamples() async throws {
    let transport = FrozenRivalDetailTransport(rivalsAll: HTTPResult(status: 404, data: Data()))
    let (session, storage, suite) = try frozenSession(transport)
    defer { storage.removePersistentDomain(forName: suite) }

    await #expect {
        _ = try await session.rivalDetail(
            forScope: .song(instruments: ["Solo_Guitar"]), rivalId: "rival9", visibleInstruments: [.lead]
        )
    } throws: { error in
        if case FestivalAPIError.publicReadFrozen(reason: "post-process", retryAfter: "30") = error { return true }
        return false
    }
}

@MainActor
@Test func frozenLeaderboardRivalDetailFallsBackToRivalsAllWhenInstrumentHasSamples() async throws {
    let transport = FrozenRivalDetailTransport(rivalsAll: HTTPResult(status: 200, data: rivalsAllBody))
    let (session, storage, suite) = try frozenSession(transport)
    defer { storage.removePersistentDomain(forName: suite) }

    let detail = try await session.rivalDetail(
        forScope: .leaderboard(instrument: "Solo_PeripheralGuitar", rankBy: .totalscore),
        rivalId: "rival9", visibleInstruments: Instrument.allCases
    )
    #expect(detail.source == RivalDetailFallback.source)
    #expect(detail.songs.map(\.songId) == ["s1"])
}

@MainActor
@Test func frozenLeaderboardRivalDetailKeepsFreezeErrorInsteadOfShowingEmptyWhenRivalsAllLacksInstrument() async throws {
    let transport = FrozenRivalDetailTransport(rivalsAll: HTTPResult(status: 200, data: rivalsAllBody))
    let (session, storage, suite) = try frozenSession(transport)
    defer { storage.removePersistentDomain(forName: suite) }

    await #expect {
        _ = try await session.rivalDetail(
            forScope: .leaderboard(instrument: "Solo_Drums", rankBy: .totalscore),
            rivalId: "rival9", visibleInstruments: Instrument.allCases
        )
    } throws: { error in
        if case FestivalAPIError.publicReadFrozen(reason: "publish", retryAfter: "30") = error { return true }
        return false
    }
}

@MainActor
@Test func partialEmptyPlusFreezeTriggersRivalsAllFallbackInsteadOfShowingNoSharedSongs() async throws {
    actor MixedTransport: HTTPTransport {
        func send(_ request: URLRequest) async throws -> HTTPResult {
            guard let path = request.url?.path else { return HTTPResult(status: 400, data: Data()) }
            switch path {
            case "/api/publication":
                return HTTPResult(status: 200, data: Data("""
                {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
                 "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
                """.utf8))
            case "/api/player/player1/rivals/all":
                return HTTPResult(status: 200, data: rivalsAllBody, headers: ["X-FST-Publication-Id": "7"])
            case "/api/player/player1/rivals/03/rival9":
                // First scope has no shared songs (404 -> empty response).
                return HTTPResult(status: 404, data: Data())
            case "/api/player/player1/rivals/30/rival9":
                // Second scope is frozen (503).
                return HTTPResult(
                    status: 503, data: Data(),
                    headers: ["Retry-After": "30", ServiceFreezeReason.header: "publish"]
                )
            default:
                return HTTPResult(status: 404, data: Data())
            }
        }
    }
    let client = try FestivalAPI(transport: MixedTransport())
    let suite = "fst.tests.rival-mixed.\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suite))
    defer { storage.removePersistentDomain(forName: suite) }
    let identity = ["accountId": "player1", "displayName": "Player"]
    storage.set(try JSONSerialization.data(withJSONObject: identity), forKey: SelectedPlayerIdentity.storageKey)
    let session = FestivalSession(factory: { client }, selectionStorage: storage)

    let detail = try await session.rivalDetail(
        forScope: .song(instruments: [
            Instrument.lead.rawValue, Instrument.bass.rawValue,
            Instrument.proLead.rawValue, Instrument.proBass.rawValue,
        ]),
        rivalId: "rival9",
        visibleInstruments: [.lead, .bass, .proLead, .proBass]
    )
    #expect(detail.source == RivalDetailFallback.source)
    #expect(detail.songs.map(\.songId) == ["s1", "s0"])
}

@MainActor
@Test func rivalBarelyWinningFallbackHydratesTitlesAndArtistsInsteadOfGuids() async throws {
    let songGuid = "9A4F3E21-5B6C-4D7E-8F9A-0123456789AB"
    let songsBody = Data("""
    {"count":1,"songs":[{"songId":"\(songGuid.lowercased())","title":"Barely Winning Anthem","artist":"The Champions","duration":180}]}
    """.utf8)
    let rivalsAll = Data("""
    {"accountId":"player1","songs":["\(songGuid)"],"combos":[{"combo":"03","above":[
     {"accountId":"rival9","displayName":"Rival Nine","direction":"above","sharedSongCount":1,
      "aheadCount":1,"behindCount":0,"rivalScore":1.0,"samples":[
       {"s":0,"i":"Solo_Guitar","ur":10,"rr":12,"us":950,"rs":940}]}],"below":[]}]}
    """.utf8)

    actor HydratingTransport: HTTPTransport {
        let songsBody: Data
        let rivalsAll: Data
        init(songsBody: Data, rivalsAll: Data) {
            self.songsBody = songsBody
            self.rivalsAll = rivalsAll
        }
        func send(_ request: URLRequest) async throws -> HTTPResult {
            guard let url = request.url else { return HTTPResult(status: 400, data: Data()) }
            let pinned = ["X-FST-Publication-Id": "7"]
            switch url.path {
            case "/api/publication":
                return HTTPResult(status: 200, data: Data("""
                {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
                 "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
                """.utf8))
            case "/api/songs":
                return HTTPResult(status: 200, data: songsBody, headers: pinned)
            case "/api/player/player1/rivals/all":
                return HTTPResult(status: 200, data: rivalsAll, headers: pinned)
            default:
                return HTTPResult(
                    status: 503, data: Data(),
                    headers: ["Retry-After": "30", ServiceFreezeReason.header: "post-process"]
                )
            }
        }
    }

    let client = try FestivalAPI(transport: HydratingTransport(songsBody: songsBody, rivalsAll: rivalsAll))
    let suite = "fst.tests.rival-hydration.\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suite))
    defer { storage.removePersistentDomain(forName: suite) }
    let identity = ["accountId": "player1", "displayName": "Player"]
    storage.set(try JSONSerialization.data(withJSONObject: identity), forKey: SelectedPlayerIdentity.storageKey)
    let session = FestivalSession(factory: { client }, selectionStorage: storage)

    // Preload the catalogue (like booting with synced Songs), then load Rival Detail fallback.
    let catalog = try await session.catalog()
    let detail = try await session.rivalDetail(
        forScope: RivalDetailScopes.hubScope(visible: [.lead, .bass]),
        rivalId: "rival9",
        visibleInstruments: [.lead, .bass]
    )
    let categories = RivalCategorization.categorize(detail.songs)
    let barelyWinning = try #require(categories.first { $0.key == "barely_winning" })
    let row = try #require(barelyWinning.songs.first)
    #expect(row.songId == songGuid)
    #expect(row.title == "Barely Winning Anthem")
    #expect(row.artist == "The Champions")

    // Direct UI hydration also fills missing title/artist without overwriting existing metadata.
    let raw = RivalSongComparison(
        songId: songGuid, title: nil, artist: nil, instrument: "Solo_Guitar",
        userRank: 10, rivalRank: 12, rankDelta: 2, userScore: 950, rivalScore: 940
    )
    let catalogSong = try #require(catalog.catalog.songs.first)
    let hydrated = raw.hydrated(with: catalogSong)
    #expect(hydrated.title == "Barely Winning Anthem")
    #expect(hydrated.artist == "The Champions")
}

