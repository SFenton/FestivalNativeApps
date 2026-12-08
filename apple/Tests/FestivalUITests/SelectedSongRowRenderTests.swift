#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

private struct SelectedRowFixtures {
    let song: Song
    let season: Int
    let profiles: [String: Data]
    /// The whole artless catalogue, observed under publication seven.
    let catalog: CatalogPayload
}

/// Force `festivalGlass` surfaces onto their deterministic, opaque fallback.
///
/// Real Liquid Glass (`glassEffect`, iOS/macOS 26+) is a live compositor effect
/// that does not reliably reproduce through `NSHostingView.cacheDisplay`, so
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

private actor HostedPlayerCardTransport: HTTPTransport {
    let profiles: [String: Data]
    private var paths: [String] = []

    /// Serve only the checked-in synthetic compact player envelopes.
    ///
    /// - Parameter profiles: Identity-keyed original fixture bytes.
    init(profiles: [String: Data]) { self.profiles = profiles }

    /// Reject writes, privileged selection headers and mixed-account reads.
    ///
    /// - Parameter request: One response-proven native public GET.
    /// - Returns: Pinned publication or the requested synthetic player.
    /// - Throws: Invalid method, header, publication or account.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else {
            throw FestivalAPIError.invalidResponse
        }
        if url.path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        let prefix = "/api/player/"
        guard url.path.hasPrefix(prefix),
              request.value(forHTTPHeaderField: "X-FST-Publication-Id") == "7",
              let profile = profiles[String(url.path.dropFirst(prefix.count))] else {
            throw FestivalAPIError.invalidPlayerProfile
        }
        paths.append(url.path)
        return HTTPResult(
            status: 200, data: profile,
            headers: ["X-FST-Publication-Id": "7"]
        )
    }

    /// Prove each selected row was backed by its own headerless profile GET.
    ///
    /// - Returns: Actual in-memory transport paths, excluding publication.
    func recordedPaths() -> [String] { paths }
}

/// Keep the original song/score fixtures coherent while omitting test-only art requests.
///
/// - Returns: Validated catalogue row, season and compact profile envelopes.
/// - Throws: Missing or internally inconsistent checked-in fixture data.
private func selectedRowFixtures() throws -> SelectedRowFixtures {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let songsURL = root.appendingPathComponent("contracts/fixtures/songs-demo.json")
    let playersURL = root.appendingPathComponent("contracts/fixtures/player-demo.json")
    let songObject = try JSONSerialization.jsonObject(with: Data(contentsOf: songsURL))
    guard var catalog = songObject as? [String: Any],
          var rows = catalog["songs"] as? [[String: Any]],
          let index = rows.firstIndex(where: { $0["songId"] as? String == "fixture-pulse" })
    else { throw FestivalAPIError.invalidCatalogue }
    for row in rows.indices { rows[row].removeValue(forKey: "albumArt") }
    catalog["songs"] = rows
    let songs = try JSONDecoder().decode(
        SongsResponse.self, from: JSONSerialization.data(withJSONObject: catalog)
    )
    try songs.validate()
    let song = try #require(songs.songs.first { $0.songId == "fixture-pulse" })
    let season = try #require(songs.currentSeason)
    #expect(song.albumArt == nil)
    let playerObject = try JSONSerialization.jsonObject(with: Data(contentsOf: playersURL))
    guard let envelope = playerObject as? [String: Any],
          let profiles = envelope["profiles"] as? [String: [String: Any]]
    else { throw FestivalAPIError.invalidPlayerProfile }
    let bytes = try profiles.mapValues { try JSONSerialization.data(withJSONObject: $0) }
    return SelectedRowFixtures(
        song: song, season: season, profiles: bytes,
        catalog: CatalogPayload(catalog: songs, publicationId: 7, observedPublicationId: 7, isStale: false)
    )
}

/// Select one validated synthetic identity without persisting score bytes.
///
/// - Parameters:
///   - accountId: Fixture account one or two.
///   - fixtures: Shared coherent score and song bytes.
/// - Returns: Available in-process score index and selected public identity.
/// - Throws: Wrong player, publication or compact score.
@MainActor
private func selectedRowSession(
    accountId: String, fixtures: SelectedRowFixtures
) async throws -> FestivalSession {
    let transport = HostedPlayerCardTransport(profiles: fixtures.profiles)
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(factory: { client })
    let result = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
    {"accountId":"\(accountId)","displayName":"Fixture Player \(accountId.suffix(1))"}
    """.utf8))
    try session.selectPlayer(result, from: await session.viewPlayer(result))
    #expect(session.playerLoadState == .available)
    #expect(await transport.recordedPaths() == ["/api/player/\(accountId)"])
    return session
}

/// Render one actual selected Song control, never a fabricated score label.
///
/// - Parameters:
///   - name: Private evidence state identifier.
///   - song: Typed charted fixture row without network-backed artwork.
///   - session: Anonymous or validated selected fixture identity.
///   - season: Current catalogue season for the inverted pill.
///   - chart: First visible or explicitly selected chart.
///   - filter: Optional real Songs instrument filter.
///   - icons: Saved Show Instrument Icons setting.
///   - visible: Enabled instrument set.
///   - metadata: Independent score-field settings.
///   - invalidLeeway: Filter Invalid Scores' leeway, or nil while it is off.
///   - shop: Optional validated synthetic Shop accent.
///   - typeSize: Ordinary or accessibility text size.
///   - size: Available native card content dimensions.
///   - profilePanel: The shell allows the wide split row (#340).
/// - Returns: Real AppKit pixels, status fills and optional private screenshot bytes.
/// - Throws: Failed native render or evidence encoding.
@MainActor
private func selectedSongRow(
    name: String, song: Song, session: FestivalSession, season: Int,
    chart: Instrument = .lead, filter: Instrument? = nil,
    icons: Bool = true, visible: Set<Instrument> = Set(Instrument.allCases),
    metadata: SongMetadataVisibility = SongMetadataVisibility(),
    invalidLeeway: Double? = nil, shop: ShopHighlight? = nil,
    typeSize: DynamicTypeSize = .large, size: CGSize = CGSize(width: 390, height: 320),
    profilePanel: Bool = false
) throws -> (data: Data, fills: (gold: Int, green: Int, red: Int)) {
    let host = nativeHostedView(
        SongRowView(
            song: song, instrument: filter, session: session, highContrast: false,
            shopHighlight: shop, profileChart: chart, catalogueObservation: 7,
            metadata: metadata,
            invalidScoreLeeway: invalidLeeway, showInstrumentIcons: icons,
            visibleInstruments: visible, currentSeason: season
        )
        .environment(\.songRowsAllowProfilePanel, profilePanel)
        .preferredColorScheme(.dark)
        .environment(\.dynamicTypeSize, typeSize)
        // Force the deterministic glass fallback: real Liquid Glass compositing
        // does not reliably reproduce on an offscreen `cacheDisplay` bitmap.
        .defaultAppStorage(deterministicGlassDefaults())
        .background(BrandTokens.appBackground),
        size: size
    )
    let image = try nativeHostedImage(host)
    let scale = CGFloat(image.width) / size.width
    #expect((1...3).contains(scale))
    #expect(abs(CGFloat(image.height) / size.height - scale) < 0.02)
    #expect(nativeHostedControlPixels(image).bright > 20)
    return (
        try nativeHostedPNG(
            image, filename: "songs-selected-\(name).png",
            environment: "FST_SONG_ROW_RENDER_OUT"
        ),
        nativeHostedStatusPixels(image)
    )
}

/// Two real selected accounts must change chips, Score/FC and visible Drums context.
@MainActor
@Test func selectedSongsRowsPaintProfileSettingsAndFirstVisibleChart() async throws {
    let fixtures = try selectedRowFixtures()
    let first = try await selectedRowSession(accountId: "fixture-player-1", fixtures: fixtures)
    let second = try await selectedRowSession(accountId: "fixture-player-2", fixtures: fixtures)
    #expect(first.selectedPlayerScores["fixture-pulse"]?[.lead]?.score == 99_900)
    #expect(second.selectedPlayerScores["fixture-pulse"]?[.lead]?.score == 99_800)
    #expect(second.selectedPlayerScores["fixture-pulse"]?[.drums]?.score == 88_800)
    let anonymous = FestivalSession(factory: { throw FestivalAPIError.invalidResource })

    let plain = try selectedSongRow(
        name: "anonymous", song: fixtures.song, session: anonymous,
        season: fixtures.season, icons: false
    )
    let firstChips = try selectedSongRow(
        name: "first-chips", song: fixtures.song, session: first, season: fixtures.season
    )
    let secondChips = try selectedSongRow(
        name: "second-chips", song: fixtures.song, session: second, season: fixtures.season
    )
    #expect(plain.data != firstChips.data)
    #expect(firstChips.data != secondChips.data)
    #expect(firstChips.fills.green > 10 && firstChips.fills.red > 10)
    #expect(secondChips.fills.gold > 10 && secondChips.fills.green > 10)
    #expect(secondChips.fills.red > 10)

    let lead = try selectedSongRow(
        name: "player-two-fc", song: fixtures.song, session: second,
        season: fixtures.season, icons: false, shop: .new
    )
    var hiddenScore = SongMetadataVisibility()
    hiddenScore.score = false
    let accuracyFirst = try selectedSongRow(
        name: "score-hidden-fc", song: fixtures.song, session: second,
        season: fixtures.season, icons: false, metadata: hiddenScore
    )
    let drums = try selectedSongRow(
        name: "filtered-drums", song: fixtures.song, session: second,
        season: fixtures.season, chart: .drums, filter: .drums
    )
    let visibleDrums = try selectedSongRow(
        name: "first-visible-drums", song: fixtures.song, session: second,
        season: fixtures.season, chart: .drums, icons: false,
        visible: [.drums, .vocals, .proDrums]
    )
    // Filter Invalid Scores shows effective scores (#613): every fixture score is
    // valid, so the row is unchanged rather than paused.
    let filteredValid = try selectedSongRow(
        name: "invalid-filter-valid", song: fixtures.song, session: second,
        season: fixtures.season, icons: false, invalidLeeway: 1, shop: .new
    )
    let largest = try selectedSongRow(
        name: "chips-ax5", song: fixtures.song, session: second,
        season: fixtures.season, typeSize: .accessibility5,
        size: CGSize(width: 390, height: 620)
    )
    #expect(lead.data != accuracyFirst.data)
    #expect(lead.data != drums.data)
    #expect(drums.data == visibleDrums.data)
    #expect(lead.data == filteredValid.data)
    #expect(lead.fills.gold > 10)
    #expect(largest.fills.gold > 10 && largest.fills.green > 10)
}

/// Compare the painted status chips and spoken order with and without a bag.
@MainActor
@Test func compactSelectedSongChipLinesIgnoreShopBag() async throws {
    let fixtures = try selectedRowFixtures()
    let player = try await selectedRowSession(accountId: "fixture-player-2", fixtures: fixtures)
    for width in [CGFloat(356), 420] {
        let size = CGSize(width: width, height: 220)
        func chipBounds(inShop: Bool) throws -> CGRect {
            let host = nativeHostedView(
                SongRowView(
                    song: fixtures.song, instrument: nil, session: player,
                    highContrast: false, inShop: inShop, profileChart: .lead,
                    catalogueObservation: 7, currentSeason: fixtures.season
                )
                .frame(width: width, height: size.height, alignment: .top)
                .preferredColorScheme(.dark)
                .defaultAppStorage(deterministicGlassDefaults())
                .background(BrandTokens.appBackground),
                size: size
            )
            let window = nativeHostedWindow(host, size: size)
            defer { window.close() }
            let image = try nativeHostedImage(host)
            let spoken = try #require(macAccessibilityTree(host).first {
                $0.spokenName.hasPrefix("Fixture Pulse")
            }).spokenName
            let chart = try #require(spoken.range(of: "Lead, full combo"))
            if inShop {
                let bag = try #require(spoken.range(of: "In the Item Shop"))
                #expect(chart.lowerBound < bag.lowerBound)
            } else {
                #expect(!spoken.contains("In the Item Shop"))
            }
            let pixelWidth = image.width
            let pixelHeight = image.height
            var bytes = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
            let drew = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: pixelWidth, height: pixelHeight,
                    bitsPerComponent: 8, bytesPerRow: pixelWidth * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
                return true
            }
            #expect(drew)
            var minX = pixelWidth, maxX = 0, minY = pixelHeight, maxY = 0, count = 0
            for y in 0..<pixelHeight {
                for x in 0..<pixelWidth {
                    let offset = (y * pixelWidth + x) * 4
                    let r = Double(bytes[offset]) / 255
                    let g = Double(bytes[offset + 1]) / 255
                    let b = Double(bytes[offset + 2]) / 255
                    let status = (r > 0.7 && g > 0.5 && b < 0.25)
                        || (r > 0.5 && g < 0.3 && b < 0.35)
                    if status {
                        minX = min(minX, x)
                        maxX = max(maxX, x)
                        minY = min(minY, y)
                        maxY = max(maxY, y)
                        count += 1
                    }
                }
            }
            #expect(count > 500)
            return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        }
        let plain = try chipBounds(inShop: false)
        let shop = try chipBounds(inShop: true)
        #expect(abs(plain.minX - shop.minX) <= 1)
        #expect(abs(plain.midX - shop.midX) <= 1)
        #expect(abs(plain.width - shop.width) <= 1)
        #expect(abs(plain.minY - shop.minY) <= 1)
        #expect(abs(plain.height - shop.height) <= 1)
    }
}

/// Wide rows split only for a selected player with a current score index (#340): no
/// profile, a narrow row or an accessibility size keeps the plain row pixel for pixel.
/// Filter Invalid Scores splits too, with effective scores (#613).
@MainActor
@Test func wideSongRowsSplitOnlyForASelectedPlayersScores() async throws {
    let fixtures = try selectedRowFixtures()
    let player = try await selectedRowSession(accountId: "fixture-player-2", fixtures: fixtures)
    let anonymous = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let wide = CGSize(width: 900, height: 200)
    func row(
        _ name: String, _ session: FestivalSession, panel: Bool, size: CGSize = wide,
        invalid: Double? = nil, typeSize: DynamicTypeSize = .large, filter: Instrument? = nil
    ) throws -> (data: Data, fills: (gold: Int, green: Int, red: Int)) {
        try selectedSongRow(
            name: name, song: fixtures.song, session: session, season: fixtures.season,
            chart: filter ?? .lead, filter: filter, invalidLeeway: invalid,
            typeSize: typeSize, size: size, profilePanel: panel
        )
    }
    let split = try row("panel-wide", player, panel: true)
    let plain = try row("panel-off-wide", player, panel: false)
    #expect(split.data != plain.data)
    #expect(split.fills.gold > 10 && split.fills.green > 10)
    // No profile: today's row.
    #expect(try row("panel-anonymous", anonymous, panel: true).data
        == row("panel-anonymous-off", anonymous, panel: false).data)
    // Too narrow for two halves.
    let narrow = CGSize(width: 560, height: 200)
    #expect(try row("panel-narrow", player, panel: true, size: narrow).data
        == row("panel-narrow-off", player, panel: false, size: narrow).data)
    // Filter Invalid Scores splits with effective scores (all valid here, so unchanged).
    #expect(try row("panel-invalid", player, panel: true, invalid: 1).data == split.data)
    // Accessibility sizes keep the stacked row.
    let tall = CGSize(width: 900, height: 620)
    #expect(try row("panel-ax", player, panel: true, size: tall, typeSize: .accessibility3).data
        == row("panel-ax-off", player, panel: false, size: tall, typeSize: .accessibility3).data)
    // One filtered chart splits too.
    #expect(try row("panel-drums", player, panel: true, filter: .drums).data
        != row("panel-drums-off", player, panel: false, filter: .drums).data)
}

/// At the 600 pt split breakpoint a compact card (all charts) can't keep its pills on
/// one line in the 282 pt half, so the row stays exactly plain; one filtered chart's
/// card may wrap there and splits (#340 review: one-line rule vs. wrap fallback).
@MainActor
@Test func wideSongRowsAtTheBreakpointKeepCompactCardsOnOneLine() async throws {
    let fixtures = try selectedRowFixtures()
    let player = try await selectedRowSession(accountId: "fixture-player-2", fixtures: fixtures)
    let threshold = CGSize(width: 600, height: 200)
    func row(_ name: String, panel: Bool, filter: Instrument? = nil) throws -> Data {
        try selectedSongRow(
            name: name, song: fixtures.song, session: player, season: fixtures.season,
            chart: filter ?? .lead, filter: filter, size: threshold, profilePanel: panel
        ).data
    }
    #expect(try row("panel-600", panel: true) == row("panel-600-off", panel: false))
    #expect(try row("panel-600-drums", panel: true, filter: .drums)
        != row("panel-600-drums-off", panel: false, filter: .drums))
}

/// A selected band's score card takes the right half of a wide row once its
/// publication-matched `/song-rows` index loads; loading, unpublished (503), unscored
/// and too-narrow rows keep the plain row (#340).
@MainActor
@Test func wideSongRowsShowTheSelectedBandsScoreCard() async throws {
    let fixtures = try selectedRowFixtures()
    let transport = HostedBandSongRowsTransport()
    let band = try selectedBandSession(
        teamKey: HostedBandSongRowsTransport.scoredTeam, transport: transport
    )
    func row(
        _ name: String, _ session: FestivalSession, panel: Bool,
        size: CGSize = CGSize(width: 900, height: 200)
    ) throws -> (data: Data, fills: (gold: Int, green: Int, red: Int)) {
        try selectedSongRow(
            name: name, song: fixtures.song, session: session, season: fixtures.season,
            size: size, profilePanel: panel
        )
    }
    // Loading: the plain row's loading state, no card.
    #expect(try row("band-loading", band, panel: true).data
        == row("band-loading-off", band, panel: false).data)

    await band.refreshSelectedBand()
    #expect(band.hasCurrentBandScores(forCatalogue: 7))
    let split = try row("band-panel-wide", band, panel: true)
    let plain = try row("band-panel-off-wide", band, panel: false)
    #expect(split.data != plain.data)
    // Gold stars on the card.
    #expect(split.fills.gold > 10)
    // The 600 pt half is narrower than the band's one-line card.
    let threshold = CGSize(width: 600, height: 200)
    #expect(try row("band-panel-600", band, panel: true, size: threshold).data
        == row("band-panel-600-off", band, panel: false, size: threshold).data)

    // No band row for this song, or an unpublished projection: plain rows.
    let empty = try selectedBandSession(
        teamKey: HostedBandSongRowsTransport.emptyTeam, transport: transport
    )
    await empty.refreshSelectedBand()
    #expect(try row("band-empty", empty, panel: true).data
        == row("band-empty-off", empty, panel: false).data)
    let down = try selectedBandSession(
        teamKey: HostedBandSongRowsTransport.unpublishedTeam, transport: transport
    )
    await down.refreshSelectedBand()
    #expect(try row("band-down", down, panel: true).data
        == row("band-down-off", down, panel: false).data)
    // Plain band rows differ by state: loading, scored pills, unavailable.
    #expect(plain.data != (try row("band-down-plain", down, panel: false).data))
}

/// The real Mac Songs list's accessibility tree for one selected profile, once Pulse's
/// row has split (or the budget runs out).
///
/// - Parameters:
///   - session: A selected player or band with a current score index.
///   - catalog: The artless catalogue under the index's publication.
///   - ready: The identifier whose appearance means the row split.
/// - Returns: Accessibility nodes in walk (VoiceOver) order.
/// - Throws: A failed hosted render.
@MainActor
private func wideSongsAccessibility(
    session: FestivalSession, catalog: CatalogPayload, ready: String
) async throws -> [MacAXNode] {
    let suiteName = "fst-songs-panel-ax-\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suiteName))
    defer { storage.removePersistentDomain(forName: suiteName) }
    storage.set(true, forKey: "fst.settings.hideShop")
    storage.set(true, forKey: "fst.accessibility.moreContrast")
    let size = CGSize(width: 1100, height: 700)
    let host = nativeHostedView(
        NavigationStack {
            SongsScreen(session: session, initialState: .loaded(catalog), isVisible: false)
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: size
    )
    let window = nativeHostedWindow(host, size: size)
    _ = try await nativeHostedSettle(host) {
        nativeHostedAccessibilityElement(ready, in: host) != nil
    }
    let nodes = macAccessibilityTree(host)
    macAccessibilityDump(nodes, name: "songs-profile-panel-\(ready)")
    withExtendedLifetime(window) {}
    return nodes
}

/// Check one split row's VoiceOver order: the song link (which doesn't read the cards),
/// then the panel container, then each expected card with its announcement.
///
/// - Parameters:
///   - nodes: The hosted tree in walk order.
///   - songId: The split row's song.
///   - cards: Expected card suffixes and the start of each announcement, in order.
private func expectPanelFollowsSong(
    _ nodes: [MacAXNode], songId: String, cards: [(id: String, label: String)],
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let elements = nodes.filter(\.isElement)
    let row = elements.firstIndex { $0.identifier == "fst.songs.row.\(songId)" }
    let panel = nodes.firstIndex { $0.identifier == "fst.songs.profile-panel.\(songId)" }
    guard let row, let panel else {
        Issue.record("Missing row or panel:\n\(nodes.map(\.description).joined(separator: "\n"))",
                     sourceLocation: sourceLocation)
        return
    }
    let link = elements[row]
    #expect(link.role == "AXButton", "\(link)", sourceLocation: sourceLocation)
    #expect(!link.spokenName.contains("Score"), "the link reads the cards: \(link)", sourceLocation: sourceLocation)
    let rowIndex = nodes.firstIndex { $0.identifier == link.identifier && $0.isElement }!
    #expect(rowIndex < panel, sourceLocation: sourceLocation)
    let prefix = "fst.songs.profile-panel.\(songId)."
    let found = nodes.enumerated().filter { $0.element.identifier.hasPrefix(prefix) }
    #expect(found.map { String($0.element.identifier.dropFirst(prefix.count)) } == cards.map(\.id),
            sourceLocation: sourceLocation)
    for ((index, node), card) in zip(found, cards) {
        #expect(index > panel && node.depth > nodes[panel].depth, "\(node)", sourceLocation: sourceLocation)
        #expect(node.isElement && node.spokenName.hasPrefix(card.label), "\(node)", sourceLocation: sourceLocation)
    }
}

/// A split row is the song's link followed by the profile panel's cards, each its own
/// labelled VoiceOver stop (`songs-profile-panel` R8, #388 review): the link must not
/// collapse them into the song.
@MainActor
@Test func wideSongRowsReadTheProfileCardsAfterTheSongLink() async throws {
    let fixtures = try selectedRowFixtures()
    let player = try await selectedRowSession(accountId: "fixture-player-2", fixtures: fixtures)
    let song = fixtures.song.songId
    let expected = try SongProfilePanelPolicy.tiles(
        song: fixtures.song, scores: player.selectedPlayerScores[song] ?? [:],
        instrumentFilter: nil, visibleInstruments: Set(Instrument.allCases),
        currentSeason: fixtures.season, visibility: SongMetadataVisibility(),
        order: MetadataField.allCases
    )
    #expect(expected.count >= 2)
    let playerTree = try await wideSongsAccessibility(
        session: player, catalog: fixtures.catalog,
        ready: "fst.songs.profile-panel.\(song).\(expected[0].id)"
    )
    expectPanelFollowsSong(playerTree, songId: song, cards: expected.map { ($0.id, $0.label + ":") })

    let band = try selectedBandSession(
        teamKey: HostedBandSongRowsTransport.scoredTeam, transport: HostedBandSongRowsTransport()
    )
    await band.refreshSelectedBand()
    let bandTree = try await wideSongsAccessibility(
        session: band, catalog: fixtures.catalog, ready: "fst.songs.profile-panel.\(song).band"
    )
    expectPanelFollowsSong(bandTree, songId: song, cards: [("band", "Fixture Duo")])
}

// MARK: - Filtered player scores (#613)

/// The fixtures with fixture-player-2's `fixture-pulse` Lead score invalid above a 2%
/// leeway but valid at 0.5% as a 95,000 variant (ranked third), and its Drums score
/// invalid above 3% with no fallback.
///
/// - Parameter fixtures: The checked-in fixtures.
/// - Returns: The same catalogue with the edited profile bytes.
/// - Throws: An unexpected fixture shape.
private func invalidScoreFixtures(_ fixtures: SelectedRowFixtures) throws -> SelectedRowFixtures {
    let raw = try #require(fixtures.profiles["fixture-player-2"])
    var profile = try #require(JSONSerialization.jsonObject(with: raw) as? [String: Any])
    var scores = try #require(profile["scores"] as? [[String: Any]])
    for index in scores.indices where scores[index]["si"] as? String == "fixture-pulse" {
        switch scores[index]["ins"] as? String {
        case "01":
            scores[index]["ml"] = 2.0
            scores[index]["vs"] = [[
                "sc": 95_000, "acc": 950, "fc": false, "st": 5, "ml": 0.5,
                "rt": [["l": 0.5, "r": 3]],
            ]]
        case "04":
            scores[index]["ml"] = 3.0
        default:
            break
        }
    }
    profile["scores"] = scores
    var profiles = fixtures.profiles
    profiles["fixture-player-2"] = try JSONSerialization.data(withJSONObject: profile)
    return SelectedRowFixtures(
        song: fixtures.song, season: fixtures.season, profiles: profiles, catalog: fixtures.catalog
    )
}

/// Host the real Songs page with Filter Invalid Scores on at a 1% leeway and read its
/// tree once the row's invalid-score indicator appears.
///
/// - Parameters:
///   - session: A selected player with a current score index.
///   - catalog: The artless catalogue.
///   - size: Host size: an iPhone-width list or a wide split list.
///   - indicator: The indicator's identifier.
/// - Returns: Nodes in VoiceOver order and the indicator's on-screen size.
/// - Throws: A failed hosted render.
@MainActor
private func filteredSongsAccessibility(
    session: FestivalSession, catalog: CatalogPayload, size: CGSize, indicator: String
) async throws -> (nodes: [MacAXNode], target: CGSize) {
    let suiteName = "fst-songs-invalid-ax-\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suiteName))
    defer { storage.removePersistentDomain(forName: suiteName) }
    storage.set(true, forKey: "fst.settings.hideShop")
    storage.set(true, forKey: "fst.accessibility.moreContrast")
    storage.set(true, forKey: "fst.settings.filterInvalidScores")
    storage.set(1.0, forKey: "fst.settings.leeway")
    let host = nativeHostedView(
        NavigationStack {
            SongsScreen(session: session, initialState: .loaded(catalog), isVisible: false)
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark),
        size: size
    )
    let window = nativeHostedWindow(host, size: size)
    _ = try await nativeHostedSettle(host) {
        nativeHostedAccessibilityElement(indicator, in: host) != nil
    }
    let nodes = macAccessibilityTree(host, navigationOrder: true)
    macAccessibilityDump(nodes, name: "songs-invalid-score-\(Int(size.width))")
    let element = try #require(nativeHostedAccessibilityElement(indicator, in: host))
    let frame = (element.value(forKey: "accessibilityFrame") as? NSRect) ?? .zero
    withExtendedLifetime(window) {}
    return (nodes, frame.size)
}

/// With Filter Invalid Scores on, a Songs row shows the selected chart's effective
/// scores (web `SongsPage.effectiveScores`): the iPhone-width row's chips read the
/// dropped Drums score as "no score", the wide row's Lead card reads the 95,000 variant
/// instead of the invalid 99,800, nothing reads "not available yet" or "paused", and
/// the row's invalid-score indicator is a labelled button of at least 44 pt read after
/// the song and before the profile panel's cards.
///
/// The macOS-hosted List's navigation order puts a wide row's link after all of its
/// overlays (the profile panel's too, which is why its own test reads raw order), so
/// row-before-indicator is asserted on the iPhone-width list, where it is honored.
@MainActor
@Test func filteredScoresShowEffectiveScoresAndAnIndicatorAfterTheSong() async throws {
    let fixtures = try invalidScoreFixtures(selectedRowFixtures())
    let player = try await selectedRowSession(accountId: "fixture-player-2", fixtures: fixtures)
    let song = fixtures.song.songId
    let indicator = "fst.songs.invalid-score.\(song)"
    for wide in [false, true] {
        let size = wide ? CGSize(width: 1100, height: 700) : CGSize(width: 390, height: 844)
        let (nodes, target) = try await filteredSongsAccessibility(
            session: player, catalog: fixtures.catalog, size: size, indicator: indicator
        )
        let dump = nodes.map(\.description).joined(separator: "\n")
        let row = try #require(nodes.firstIndex {
            $0.isElement && $0.identifier == "fst.songs.row.\(song)"
        }, "\(dump)")
        let button = try #require(nodes.firstIndex {
            $0.isElement && $0.identifier == indicator
        }, "\(dump)")
        #expect(nodes[button].role == "AXButton", "\(nodes[button])")
        #expect(nodes[button].spokenName == InvalidScoreWarning.accessibilityLabel)
        #expect(target.width >= 44 && target.height >= 44, "\(target)")
        #expect(!dump.contains("not available yet"), "\(dump)")
        #expect(!dump.contains("paused while Filter Invalid Scores"), "\(dump)")
        if wide {
            let panel = try #require(nodes.firstIndex {
                $0.identifier == "fst.songs.profile-panel.\(song)"
            }, "\(dump)")
            #expect(button < panel, "\(dump)")
            let lead = try #require(nodes.first {
                $0.identifier == "fst.songs.profile-panel.\(song).\(Instrument.lead.rawValue)"
            }, "\(dump)")
            #expect(lead.spokenName.contains("95,000") && !lead.spokenName.contains("99,800"), "\(lead)")
        } else {
            #expect(row < button, "\(dump)")
            #expect(nodes[row].spokenName.contains("Lead, scored; Bass, no score; Drums, no score"),
                    "\(nodes[row])")
        }
    }
}

// MARK: - Song Row Visual Order (#372)

/// A deliberately non-default saved Song Row Visual Order: Stars, Percentile, Accuracy,
/// then Score (the web default leads with Score).
private let reversedSongRowOrder: [MetadataField] = [
    .stars, .percentile, .percentage, .score, .season, .intensity, .difficulty, .lastPlayed,
]

/// Host a real Songs view with a persisted, non-default Song Row Visual Order, then
/// turn Independent Visual Order on in the live host and read the tree after each state.
///
/// - Parameters:
///   - size: Host size.
///   - ready: True once the row (or its profile panel) shows scores.
///   - content: The real `SongRowView` or `SongsScreen` under test.
/// - Returns: Accessibility trees with Independent Visual Order off, then on.
/// - Throws: A failed hosted render.
@MainActor
private func visualOrderTrees<Content: View>(
    size: CGSize, ready: @escaping @MainActor (NSView) -> Bool,
    @ViewBuilder content: () -> Content
) async throws -> (off: [MacAXNode], on: [MacAXNode]) {
    let suiteName = "fst-song-row-order-\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suiteName))
    defer { storage.removePersistentDomain(forName: suiteName) }
    storage.set(true, forKey: "fst.accessibility.moreContrast")
    storage.set(true, forKey: "fst.settings.hideShop")
    storage.set(SettingsOrder.encode(reversedSongRowOrder), forKey: "fst.settings.songRowVisualOrder")
    storage.set(false, forKey: "fst.settings.enableVisualOrder")
    let host = nativeHostedView(
        content().defaultAppStorage(storage).preferredColorScheme(.dark), size: size
    )
    let window = nativeHostedWindow(host, size: size)
    defer { window.orderOut(nil) }
    _ = try await nativeHostedSettle(host) { ready(host) }
    let off = macAccessibilityTree(host)
    storage.set(true, forKey: "fst.settings.enableVisualOrder")
    _ = try await nativeHostedSettle(host) {
        macAccessibilityTree(host).map(\.description) != off.map(\.description)
    }
    return (off, macAccessibilityTree(host))
}

/// The pill identifiers' field names in a node's (combined) identifier, in order.
///
/// - Parameters:
///   - nodes: A hosted tree.
///   - songId: The row's song.
/// - Returns: Field names such as `score`, `accuracy`, from the first node that has them.
private func pillOrder(_ nodes: [MacAXNode], songId: String) -> [String] {
    let prefix = "fst.songs.metadata."
    let suffix = ".\(songId)"
    guard let node = nodes.first(where: { $0.identifier.contains(prefix) }) else { return [] }
    return node.identifier.components(separatedBy: prefix).compactMap { part in
        let trimmed = part.hasSuffix("-") ? String(part.dropLast()) : part
        return trimmed.hasSuffix(suffix) ? String(trimmed.dropLast(suffix.count)) : nil
    }
}

/// Songs rows follow a saved Song Row Visual Order only while Independent Visual Order
/// is on (web `SongsPage.visibleMetadataOrder`, `songs-profile-panel` R3, #372): a plain
/// row's pills and a wide row's profile-panel card both keep the web default
/// (Score, Accuracy, Percentile, Stars, …) while it is off, and switch to the saved
/// order (Stars, Percentile, Accuracy, Score) live when it turns on.
@MainActor
@Test func songRowsFollowSavedVisualOrderOnlyWhileEnabled() async throws {
    let fixtures = try selectedRowFixtures()
    let player = try await selectedRowSession(accountId: "fixture-player-2", fixtures: fixtures)
    let song = fixtures.song.songId

    let plain = try await visualOrderTrees(
        size: CGSize(width: 390, height: 320),
        ready: { nativeHostedAccessibility($0).contains("Score") }
    ) {
        SongRowView(
            song: fixtures.song, instrument: nil, session: player, highContrast: false,
            shopHighlight: nil, profileChart: .lead, catalogueObservation: 7,
            metadata: SongMetadataVisibility(),
            showInstrumentIcons: false, visibleInstruments: Set(Instrument.allCases),
            currentSeason: fixtures.season
        )
        .background(BrandTokens.appBackground)
    }
    #expect(pillOrder(plain.off, songId: song)
        == ["score", "accuracy", "percentile", "stars", "season", "intensity", "difficulty"])
    #expect(pillOrder(plain.on, songId: song)
        == ["stars", "percentile", "accuracy", "score", "season", "intensity", "difficulty"])
    let plainOn = try #require(plain.on.first { $0.identifier.contains("fst.songs.metadata.") })
    #expect(plainOn.spokenName.contains("5 stars, Top 10%, Full combo"), "\(plainOn)")

    let card = "fst.songs.profile-panel.\(song).\(Instrument.lead.rawValue)"
    let wide = try await visualOrderTrees(
        size: CGSize(width: 1100, height: 700),
        ready: { nativeHostedAccessibilityElement(card, in: $0) != nil }
    ) {
        NavigationStack {
            SongsScreen(session: player, initialState: .loaded(fixtures.catalog), isVisible: false)
        }
    }
    let leadOff = try #require(wide.off.first { $0.identifier == card })
    let leadOn = try #require(wide.on.first { $0.identifier == card })
    #expect(leadOff.spokenName.hasPrefix("Lead: Score 99,800, Full combo"), "\(leadOff)")
    #expect(leadOn.spokenName.hasPrefix("Lead: 5 stars, Top 10%, Full combo"), "\(leadOn)")
    #expect(leadOn.spokenName.contains("Score 99,800"), "\(leadOn)")
}

/// The same anonymous native card must paint the source's optional duration.
@MainActor
@Test func songRowPaintsOptionalCatalogueDuration() throws {
    let plain = try JSONDecoder().decode(Song.self, from: Data("""
    {"songId":"fixture-duration","title":"Fixture Ballad","artist":"Test Ensemble",
     "year":2026}
    """.utf8))
    let timed = try JSONDecoder().decode(Song.self, from: Data("""
    {"songId":"fixture-duration","title":"Fixture Ballad","artist":"Test Ensemble",
     "year":2026,"durationSeconds":366}
    """.utf8))
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let withoutDuration = try selectedSongRow(
        name: "without-duration", song: plain, session: session, season: 9, icons: false
    )
    let withDuration = try selectedSongRow(
        name: "with-duration", song: timed, session: session, season: 9, icons: false
    )
    #expect(withoutDuration.data != withDuration.data)
}
#endif
