import AppKit
import Foundation
import Testing
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

actor ArtworkFixtureTransport: HTTPTransport {
    let data: Data
    private var calls = 0

    /// Supply a PNG fixture without a live CDN request.
    ///
    /// - Parameter data: Original generated artwork bytes.
    init(data: Data) { self.data = data }

    /// Return one observable image response.
    ///
    /// - Parameter request: Local fixture image request.
    /// - Returns: PNG image bytes with the expected MIME type.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        calls += 1
        return HTTPResult(status: 200, data: data, headers: ["Content-Type": "image/png"])
    }

    /// Count actual HTTP sends rather than UI appearances.
    ///
    /// - Returns: Number of transport calls.
    func requestCount() -> Int { calls }
}

enum CatalogScenario: CaseIterable, Sendable, Equatable {
    case loading, populated, offline, empty, failure, refreshFailure
}

enum ScoreScenario: CaseIterable, Sendable {
    case loading, populated, offline, empty, failure
}

enum ScoreAccuracyScenario: CaseIterable, Sendable {
    case missing, unknownFullCombo, nonFullComboLow, fullCombo, fullComboWithoutAccuracy
}

/// Each offline banner exposes the response's actual provenance, not just recency.
@Test func offlineLabelsDistinguishUnverifiedFromPublicationBoundData() {
    #expect(OfflineDisclosure.label(.songs, publicationId: nil)
            == "Offline - last seen songs (publication unverified)")
    #expect(OfflineDisclosure.label(.scores, publicationId: nil)
            == "Offline - last seen scores (publication unverified)")
    #expect(OfflineDisclosure.label(.paths, publicationId: nil)
            == "Offline - last seen paths (publication unverified)")
    #expect(OfflineDisclosure.label(.shop, publicationId: nil)
            == "Offline - last seen shop (publication unverified)")
    #expect(OfflineDisclosure.label(.songs, publicationId: 7)
            == "Offline - showing cached songs")
    #expect(OfflineDisclosure.label(.scores, publicationId: 7)
            == "Offline - showing cached scores")
    #expect(OfflineDisclosure.label(.paths, publicationId: 7)
            == "Offline - showing cached paths")
    #expect(OfflineDisclosure.label(.shop, publicationId: 7)
            == "Offline - showing cached shop")
}

/// Decode fixtures using the same strict wire models as the native app.
///
/// - Parameter index: Song fixture to render.
/// - Returns: Valid catalog song without network-dependent artwork.
private func fixtureSong(_ index: Int = 1) throws -> Song {
    try JSONDecoder().decode(Song.self, from: Data("""
    {"songId":"fixture-\(index)","title":"Fixture \(index)","artist":"Fixture Artist",
     "year":2026,"difficulty":{"guitar":\(index),"bass":3}}
    """.utf8))
}

/// Create loaded/empty/offline states without making a live request.
///
/// - Parameters:
///   - count: Number of fixture songs.
///   - stale: Whether the screen should announce memory-cached offline data.
/// - Returns: A validated catalogue payload.
func fixtureCatalogue(count: Int, stale: Bool = false) throws -> CatalogPayload {
    let songs = try (1...max(1, count)).prefix(count).map(fixtureSong)
    let catalog = SongsResponse(count: count, currentSeason: 9, songs: songs)
    try catalog.validate()
    return CatalogPayload(
        catalog: catalog, publicationId: 7, observedPublicationId: 7, isStale: stale
    )
}

/// Build a 26-total leaderboard with either visible rows or an empty page.
///
/// - Parameters:
///   - visible: Number of rows on this page.
///   - stale: Whether the page is loaded from warm offline memory.
/// - Returns: Native validated response and freshness.
private func fixtureLeaderboard(visible: Int, stale: Bool = false) throws -> LeaderboardPayload {
    let rows = (1...max(1, visible)).prefix(visible).map { rank in
        #"{"accountId":"fixture-player-"# + String(rank)
            + #"","displayName":"Player ","score":90000,"rank":"#
            + String(rank) + "}"
    }.joined(separator: ",")
    let data = Data("""
    {"songId":"fixture-1","instrument":"Solo_Guitar","count":\(visible),
     "localEntries":26,"totalEntries":26,"entries":[\(rows)]}
    """.utf8)
    let result = try JSONDecoder().decode(LeaderboardResponse.self, from: data)
    try result.validate(songId: "fixture-1", instrument: .lead)
    return LeaderboardPayload(
        page: 1, leaderboard: result, publicationId: 7,
        observedPublicationId: 7, isStale: stale
    )
}

/// Build one synthetic score state without exposing live player identity or network.
///
/// - Parameters:
///   - accuracy: Expanded service percentage, or nil when it was not reported.
///   - fullCombo: Explicit flag, or nil when its status is unknown.
/// - Returns: A validated, offline-only preview payload.
/// - Throws: Invalid test JSON or leaderboard shape.
private func fixtureAccuracyScore(
    accuracy: Int?, fullCombo: Bool?
) throws -> LeaderboardPayload {
    let accuracyField = accuracy.map { ",\"accuracy\":\($0)" } ?? ""
    let comboField = fullCombo.map { ",\"isFullCombo\":\($0 ? "true" : "false")" } ?? ""
    let data = Data("""
    {"songId":"fixture-1","instrument":"Solo_Guitar","count":1,
     "localEntries":1,"totalEntries":1,"entries":[{
       "accountId":"fixture-player-1","displayName":"Fixture Player",
       "score":99900,"rank":1\(accuracyField)\(comboField)}]}
    """.utf8)
    let result = try JSONDecoder().decode(LeaderboardResponse.self, from: data)
    try result.validate(songId: "fixture-1", instrument: .lead)
    return LeaderboardPayload(
        page: 1, leaderboard: result, publicationId: 7,
        observedPublicationId: 7, isStale: false
    )
}

/// Any unexpected request fails, preventing test screenshots from using the network.
@MainActor
private func offlineSession() -> FestivalSession {
    FestivalSession(factory: { throw FestivalAPIError.invalidResource })
}

/// Force `festivalGlass` surfaces onto their deterministic, opaque fallback.
///
/// Real Liquid Glass (`glassEffect`, iOS/macOS 26+) is a live compositor effect
/// that does not reliably reproduce through `native host.cacheDisplay`, so
/// pixel-diffed hosted tests opt into the same "Increase Contrast" fallback a
/// person can already choose in Settings.
///
/// - Returns: A throwaway `UserDefaults` suite with `moreContrast` enabled.
@MainActor
private func deterministicGlassDefaults() -> UserDefaults {
    let suiteName = "fst-glass-fallback-\(UUID().uuidString)"
    let storage = UserDefaults(suiteName: suiteName)!
    storage.set(true, forKey: "fst.accessibility.moreContrast")
    return storage
}

/// Glass fallback plus Reduce Motion, for Song Detail previews whose rows use the
/// load-in fade (otherwise captured mid-animation).
@MainActor
private func deterministicPreviewDefaults() -> UserDefaults {
    let storage = deterministicGlassDefaults()
    storage.set(true, forKey: "fst.accessibility.reduceMotion")
    return storage
}

/// Render a hosted macOS state at a consistent window size.
///
/// - Parameter content: Native view with a fixture-backed state.
/// - Returns: Snapshot image whose size and content can be asserted.

/// Individually exercise loading, populated, offline, empty and error catalogue views.

/// Compare empty-result snapshots so a warning cannot disappear with the list.
@MainActor
@Test func emptySearchStillShowsFreshnessAndNavigationNotices() throws {
    let catalog = try fixtureCatalogue(count: 2)
    let unpinned = CatalogPayload(
        catalog: catalog.catalog, publicationId: nil, observedPublicationId: 7, isStale: false
    )
    let unverifiedOffline = CatalogPayload(
        catalog: catalog.catalog, publicationId: nil, observedPublicationId: 7, isStale: true
    )
    for payload in [unpinned, unverifiedOffline] {
        let pipeline = SongsPipeline(
            session: offlineSession(), payload: payload, settings: SongsSettings(),
            instrument: nil, visibleInstruments: Set(Instrument.allCases)
        )
        #expect(pipeline.disclosures(refreshFailure: nil, shopRefreshFailure: nil).isEmpty)
    }
    let pipeline = SongsPipeline(
        session: offlineSession(), payload: catalog, settings: SongsSettings(),
        instrument: nil, visibleInstruments: Set(Instrument.allCases)
    )
    #expect(pipeline.disclosures(refreshFailure: "Update unavailable", shopRefreshFailure: nil)
        .contains(.refreshError("Update unavailable")))
}

/// Unsigned live scores do not add implementation-provenance UI.

/// Draw the real row body: high contrast and an instrument must change pixels.

/// Render the app's retained-list warning without AppKit-backed List placeholders.

/// Detail intensity and leaderboard destinations render without a selected profile.

/// The same preview control paints loading, scores, empty, stale and retry states.

/// View Full Leaderboard ends the preview's group card inside it (view-all-cta R1,
/// #382): 10 pt from the card's edges below the last row, and spoken label first
/// ("View Full Leaderboard, Lead"; R4).

/// Unknown FC is graded, explicit FC has gold, and missing data paints neither.

/// Pagination/footer states remain visible at both score and empty boundaries.

/// A scene's client remains identical across navigation within that process.
@MainActor
@Test func sceneReusesOnePublicationClient() throws {
    let expected = try FestivalAPI()
    let session = FestivalSession(factory: { expected })
    #expect(try session.client() === expected)
    #expect(try session.client() === expected)
}

/// A rendered original image differs from an unavailable-art placeholder.

/// A hosted tile downloads once, then reuses process memory on a second visit.
@MainActor
@Test func artworkTileLoadsOnlyOncePerSession() async throws {
    let asset = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = ArtworkFixtureTransport(data: try Data(contentsOf: asset))
    let client = try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!)
    let cache = ArtworkCache(transport: transport)
    let url = try #require(try await client.artworkURL("/__fixture__/art/pulse.png"))
    #expect(!(try await cache.load(url)).fromMemory)
    #expect((try await cache.load(url)).fromMemory)
    #expect(await transport.requestCount() == 1)
    #expect(ArtworkTile.decodedEdge(for: 56) == 168)
}

/// Distinct typed route paths render different content, not the Songs root.
