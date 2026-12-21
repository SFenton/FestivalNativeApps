#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

/// Distinguish real validated Shop membership from a saved, paused sort.
private struct HostedSongsScenario {
    let name: String
    let shop: HostedShopScenario
    let mode: SongSortMode
    let hideShop: Bool
    let search: String
    let filter: Instrument?
    let stale: Bool
    let size: CGSize
    var generalFilter = SongGeneralFilter()
    var playerScoreFilter = SongPlayerScoreFilter()
    var selectPlayer = false
    var restorePlayerLoading = false
    var invalidScoreFiltering = false
    var invalidSavedFilter = false
}

/// Decode one coherent selected player without adding account fixture bytes to the app.
///
/// - Returns: The original checked-in compact player envelope.
/// - Throws: A missing or malformed synthetic profile fixture.
private func hostedFilterPlayer() throws -> Data {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: root.appendingPathComponent(
        "contracts/fixtures/player-demo.json"
    ))
    guard let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let profiles = envelope["profiles"] as? [String: Any],
          let player = profiles["fixture-player-2"] as? [String: Any] else {
        throw FestivalAPIError.invalidPlayerProfile
    }
    return try JSONSerialization.data(withJSONObject: player)
}

/// Give the newer publication a distinct Lead score without changing the old fixture.
///
/// - Returns: Validated fixture identity with a changed generation-eight score.
/// - Throws: Missing or unexpected original player-score bytes.
private func hostedRolloverPlayer() throws -> Data {
    guard var player = try JSONSerialization.jsonObject(with: hostedFilterPlayer())
            as? [String: Any],
          var scores = player["scores"] as? [[String: Any]],
          let index = scores.firstIndex(where: {
              $0["si"] as? String == "fixture-pulse" && $0["ins"] as? String == "01"
          }),
          scores[index]["sc"] as? Int == 99_800 else {
        throw FestivalAPIError.invalidPlayerProfile
    }
    scores[index]["sc"] = 99_850
    player["scores"] = scores
    return try JSONSerialization.data(withJSONObject: player)
}

/// Find the first pixel row holding the red Leaving Tomorrow status border.
///
/// Scans every pixel (the shared sampler strides by 4 and can miss a thin border).
///
/// - Parameters:
///   - image: Hosted Songs render.
///   - maxPoints: Height of the top band to scan, in points.
///   - scale: Pixels per point of `image`.
/// - Returns: The row's offset in points, or nil when the band has no red border.
@MainActor
private func hostedFirstRedRow(_ image: CGImage, maxPoints: CGFloat, scale: CGFloat) -> CGFloat? {
    let bitmap = NSBitmapImageRep(cgImage: image)
    let rows = min(image.height, Int(maxPoints * scale))
    for y in 0..<rows {
        for x in 0..<image.width {
            guard let color = bitmap.colorAt(x: x, y: y) else { continue }
            if color.redComponent > 0.5 && color.greenComponent < 0.3
                && color.blueComponent < 0.35 {
                return CGFloat(y) / scale
            }
        }
    }
    return nil
}

/// Render a publication-backed Songs list without mounting the active network tasks.
///
/// - Parameters:
///   - scenario: Saved sort, effective Shop, search, chart and freshness state.
///   - fixtures: Original committed Shop and catalogue wire bytes.
/// - Returns: Native pixels and rendered red/gold Shop status.
/// - Throws: A failed explicit Shop outcome, invalid catalogue or missing List.

/// Shop grouping, paused preferences, true empty/error, search and offline differ.

/// New Shop and player data must not filter, sort or badge retained older Songs.

/// A current 200 score index with no Bass row is a confirmed empty result, not a
/// placeholder that should repeat "No Bass score" beneath every Songs title.
@MainActor
@Test func confirmedUnscoredRowsPresentSongInfoOnly() async throws {
    let fixtures = try shopFixtureBytes()
    let transport = HostedShopTransport(
        scenario: .populated, offers: fixtures.offers, catalogue: fixtures.catalogue,
        player: try hostedFilterPlayer()
    )
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(factory: { client })
    let payload = try await session.catalog()
    let selection = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
    {"accountId":"fixture-player-2","displayName":"Fixture Player 2"}
    """.utf8))
    try session.selectPlayer(selection, from: try await session.viewPlayer(selection))
    let song = try #require(payload.catalog.songs.first { $0.songId == "fixture-pulse" })
    #expect(song.supports(.bass))
    #expect(session.selectedPlayerScores[song.songId]?[.bass] == nil)
    let presentation = SongRowPresentation(
        song: song, instrument: .bass, session: session, profileChart: .bass,
        catalogueObservation: payload.observedPublicationId,
        metadata: SongMetadataVisibility(), invalidScoreLeeway: nil,
        overThresholdCharts: [], showInstrumentIcons: false,
        visibleInstruments: [.bass], currentSeason: payload.catalog.currentSeason,
        isShopRow: false, fieldOrder: MetadataField.defaultSongRowOrder
    )
    guard case .none = presentation.profileContent else {
        Issue.record("Confirmed Bass absence must not draw a profile summary.")
        return
    }
    #expect(presentation.structuredScore == nil)
    #expect(presentation.structuredFields == nil)
}

/// Serve the unfiltered precomputed profile with the catalogue's publication.
private struct LastPlayedRowTransport: HTTPTransport {
    let catalogue: HostedShopTransport
    let player: Data

    /// - Parameter request: Publication-pinned fixture request.
    /// - Returns: The synthetic profile or the catalogue transport's response.
    /// - Throws: Invalid profile requests or errors from the catalogue transport.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard request.url?.path == "/api/player/fixture-player-1" else {
            return try await catalogue.send(request)
        }
        guard request.httpMethod == "GET", request.url?.query == nil,
              request.value(forHTTPHeaderField: "X-FST-Publication-Id") == "7",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else {
            throw FestivalAPIError.invalidResponse
        }
        return HTTPResult(status: 200, data: player, headers: ["X-FST-Publication-Id": "7"])
    }
}

/// Seven-digit precomputed `lp` values render as dates on unfiltered Last Played rows.
@MainActor
@Test func precomputedLastPlayedFractionRendersUnfilteredSongRows() async throws {
    let player = Data("""
    {"accountId":"fixture-player-1","displayName":"Fixture Player 1","totalScores":2,"scores":[
     {"si":"fixture-pulse","ins":"01","sc":99900,"acc":979,"fc":false,"st":5,"dif":3,"sn":9,"pct":0.038461538461538464,"rk":1,"te":26,"lp":"2024-01-05T00:00:00.0000000Z"},
     {"si":"fixture-orbit","ins":"01","sc":99900,"acc":979,"fc":false,"st":5,"dif":3,"sn":9,"pct":0.038461538461538464,"rk":1,"te":26,"lp":"2024-01-07T18:30:15.1234560Z"}]}
    """.utf8)
    let fixtures = try shopFixtureBytes()
    let catalogue = HostedShopTransport(
        scenario: .populated, offers: fixtures.offers, catalogue: fixtures.catalogue
    )
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8080")!,
        transport: LastPlayedRowTransport(catalogue: catalogue, player: player)
    )
    let settings = try #require(UserDefaults(suiteName: "fst.tests.last-played.\(UUID().uuidString)"))
    let session = FestivalSession(
        factory: { client }, selectionStorage: nil, artworkSettingsStorage: settings
    )
    let payload = try await session.catalog()
    let selection = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
    {"accountId":"fixture-player-1","displayName":"Fixture Player 1"}
    """.utf8))
    let profile = try await session.viewPlayer(selection)
    try session.selectPlayer(selection, from: profile)
    let cases: [(String, String, TimeInterval)] = [
        ("fixture-pulse", "2024-01-05T00:00:00.0000000Z", 1_704_412_800),
        ("fixture-orbit", "2024-01-07T18:30:15.1234560Z", 1_704_652_215),
    ]
    for (songId, wire, seconds) in cases {
        let song = try #require(payload.catalog.songs.first { $0.songId == songId })
        let score = try #require(session.selectedPlayerScores[songId]?[.lead])
        #expect(score.lastPlayedAt == wire)
        #expect(score.validLastPlayedAt == nil)
        let expected = Date(timeIntervalSince1970: seconds)
            .formatted(date: .abbreviated, time: .omitted)
        for profileChart: Instrument? in [.lead, nil] {
            let presentation = SongRowPresentation(
                song: song, instrument: nil, session: session, profileChart: profileChart,
                catalogueObservation: payload.observedPublicationId,
                metadata: SongMetadataVisibility(), invalidScoreLeeway: nil,
                overThresholdCharts: [], showInstrumentIcons: false,
                visibleInstruments: [.lead], currentSeason: payload.catalog.currentSeason,
                isShopRow: false, fieldOrder: MetadataField.defaultSongRowOrder,
                sortMode: .lastPlayed
            )
            #expect(presentation.scoreDataCurrent)
            let fields = try #require(presentation.structuredFields).get()
            #expect(fields.first == .lastPlayedChart(expected, .lead))
        }
    }
}

/// Paint a real selected account's score freshness without issuing page-owned GETs.
///
/// - Parameters:
///   - session: Stored identity with loading, syncing, denied or available scores.
///   - catalog: Response-validated synthetic song list under publication seven.
///   - storage: Isolated Settings flags shared with the offscreen view.
///   - name: Deterministic private visual-state identifier.
/// - Returns: Native pixels and a measured readable warning/status accent.
/// - Throws: Missing AppKit List rows or evidence bytes.

/// Identity-only restore, 202, 403 and recovery must never reuse stale score cards.
#endif
