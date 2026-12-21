import Foundation
import Testing
import FestivalCore
@testable import FestivalUI

// MARK: - Controlled reads

/// The catalogue continuation deliberately ignores task cancellation, as a transport may.
actor GlobalSearchTestTransport: HTTPTransport {
    private let holdCatalogue: Bool
    private let holdSecondCatalogue: Bool
    private let holdNetwork: Bool
    private var catalogueReads = 0
    private var networkReads = 0
    private var catalogueWaiters: [Int: CheckedContinuation<Void, Never>] = [:]
    private var networkWaiters: [CheckedContinuation<Void, Never>] = []
    private var catalogueStarted: [Int: [CheckedContinuation<Void, Never>]] = [:]
    private var networkStarted: [CheckedContinuation<Void, Never>] = []
    private var catalogueReleased: Set<Int> = []
    private var networkReleased = false

    init(holdCatalogue: Bool = false, holdSecondCatalogue: Bool = false, holdNetwork: Bool = false) {
        self.holdCatalogue = holdCatalogue
        self.holdSecondCatalogue = holdSecondCatalogue
        self.holdNetwork = holdNetwork
    }

    /// Waits until a catalogue read starts, including when it already started.
    func waitForCatalogue(_ count: Int) async {
        if catalogueReads >= count { return }
        await withCheckedContinuation { catalogueStarted[count, default: []].append($0) }
    }

    /// Waits for both parallel network sections, including when they already started.
    func waitForNetwork() async {
        if networkReads >= 2 { return }
        await withCheckedContinuation { networkStarted.append($0) }
    }

    /// Releases a catalogue read without checking the caller's cancellation.
    func releaseCatalogue(_ count: Int = 1) {
        catalogueReleased.insert(count)
        catalogueWaiters.removeValue(forKey: count)?.resume()
    }

    /// Releases both network reads, allowing the newer search to settle.
    func releaseNetwork() {
        networkReleased = true
        let waiters = networkWaiters
        networkWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    /// The same delayed catalogue data used by an injected model read or a real session read.
    func catalogue() async throws -> [Song] {
        try JSONDecoder().decode(SongsResponse.self, from: Data(await catalogueResponse().utf8)).songs
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let path = request.url?.path, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else { throw FestivalAPIError.invalidResponse }
        switch path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/songs":
            return HTTPResult(status: 200, data: Data(await catalogueResponse().utf8),
                              headers: ["X-FST-Publication-Id": "7"])
        case "/api/account/search", "/api/bands/search":
            networkReads += 1
            if networkReads >= 2 {
                let waiters = networkStarted
                networkStarted = []
                for waiter in waiters { waiter.resume() }
            }
            if holdNetwork, !networkReleased {
                await withCheckedContinuation { networkWaiters.append($0) }
            }
            return HTTPResult(status: 200, data: Data(#"{"results":[]}"#.utf8))
        default:
            throw FestivalAPIError.invalidResponse
        }
    }

    private func catalogueResponse() async -> String {
        catalogueReads += 1
        let count = catalogueReads
        let waiters = catalogueStarted.removeValue(forKey: count) ?? []
        for waiter in waiters { waiter.resume() }
        if (holdCatalogue && count == 1 || holdSecondCatalogue && count == 2),
           !catalogueReleased.contains(count) {
            await withCheckedContinuation { catalogueWaiters[count] = $0 }
        }
        let title = count == 1 ? "Alpha" : "Beta"
        return """
        {"count":1,"songs":[{"songId":"fixture-\(title.lowercased())","title":"\(title)","artist":"Synthetic"}]}
        """
    }
}

/// Builds a session whose reads are all backed by the in-process fixture.
@MainActor
func globalSearchTestSession(_ transport: GlobalSearchTestTransport) throws -> FestivalSession {
    let origin = try #require(URL(string: "http://127.0.0.1:8181"))
    let api = try FestivalAPI(baseURL: origin, transport: transport)
    return FestivalSession(factory: { api })
}

// MARK: - Generation

@MainActor
@Test(arguments: [false, true])
func globalSearchCancelledCatalogueCannotOverwriteNewerResultsOrLoading(_ settleNetworkFirst: Bool) async throws {
    let transport = GlobalSearchTestTransport(holdCatalogue: true, holdNetwork: true)
    let session = try globalSearchTestSession(transport)
    let model = GlobalSearchModel()
    model.query = "Alpha"
    let old = Task { @MainActor in
        await model.search(session: session, loadCatalogue: { try await transport.catalogue() })
    }
    await transport.waitForCatalogue(1)
    #expect(model.songState == .loading)
    old.cancel()
    model.query = "Beta"
    let newer = Task { @MainActor in
        await model.search(session: session, loadCatalogue: { try await transport.catalogue() })
    }
    await transport.waitForNetwork()
    #expect(model.songs.map(\.title) == ["Beta"])
    #expect(model.songState == .ready)
    #expect(model.playerState == .loading && model.bandState == .loading)

    if settleNetworkFirst {
        await transport.releaseNetwork()
        await newer.value
        #expect(model.playerState == .ready && model.bandState == .ready)
    }
    await transport.releaseCatalogue()
    await old.value
    #expect(model.songs.map(\.title) == ["Beta"])
    #expect(model.songState == .ready)
    let expected: GlobalSearchModel.SectionState = settleNetworkFirst ? .ready : .loading
    #expect(model.playerState == expected && model.bandState == expected)
    if !settleNetworkFirst {
        await transport.releaseNetwork()
        await newer.value
        #expect(model.playerState == .ready && model.bandState == .ready)
    }

    model.query = "Alpha"
    await model.search(session: session)
    #expect(model.songs.isEmpty)
    #expect(model.songState == .ready)
}

/// The previous completion must not mark a newer, still-pending catalogue as ready.
@MainActor
@Test func globalSearchCancelledCatalogueCannotEndNewerCatalogueLoading() async throws {
    let transport = GlobalSearchTestTransport(holdCatalogue: true, holdSecondCatalogue: true)
    let session = try globalSearchTestSession(transport)
    let model = GlobalSearchModel()
    model.query = "Alpha"
    let old = Task { @MainActor in
        await model.search(session: session, loadCatalogue: { try await transport.catalogue() })
    }
    await transport.waitForCatalogue(1)
    old.cancel()
    model.query = "Beta"
    let newer = Task { @MainActor in
        await model.search(session: session, loadCatalogue: { try await transport.catalogue() })
    }
    await transport.waitForCatalogue(2)
    await transport.releaseCatalogue()
    await old.value
    #expect(model.songs.isEmpty)
    #expect(model.songState == .loading)
    #expect(model.playerState == .idle && model.bandState == .idle)

    await transport.releaseCatalogue(2)
    await newer.value
    #expect(model.songs.map(\.title) == ["Beta"])
    #expect(model.songState == .ready)
    #expect(model.playerState == .ready && model.bandState == .ready)
}

/// A field edit is itself a fence, even before a new task starts or the old task is cancelled.
@MainActor
@Test func globalSearchChangedQueryRejectsUncancelledLateCatalogue() async throws {
    let transport = GlobalSearchTestTransport(holdCatalogue: true)
    let session = try globalSearchTestSession(transport)
    let model = GlobalSearchModel()
    model.query = "Alpha"
    let old = Task { @MainActor in
        await model.search(session: session, loadCatalogue: { try await transport.catalogue() })
    }
    await transport.waitForCatalogue(1)
    model.query = "Beta"
    await transport.releaseCatalogue()
    await old.value
    #expect(model.songs.isEmpty)
    #expect(model.songState == .loading)
    #expect(model.playerState == .idle && model.bandState == .idle)
}
