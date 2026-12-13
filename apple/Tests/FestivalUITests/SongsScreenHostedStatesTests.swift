#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import SwiftUI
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
@MainActor
private func hostedSongsState(
    _ scenario: HostedSongsScenario, fixtures: (offers: Data, catalogue: Data)
) async throws -> (data: Data, fills: (gold: Int, green: Int, red: Int)) {
    let suiteName = "fst-songs-host-\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suiteName))
    defer { storage.removePersistentDomain(forName: suiteName) }
    storage.set(true, forKey: "fst.accessibility.lessTransparency")
    // Real Liquid Glass rows do not reproduce through NSHostingView.cacheDisplay;
    // force the same deterministic fallback a person can pick in Settings.
    storage.set(true, forKey: "fst.accessibility.moreContrast")
    storage.set(scenario.mode.rawValue, forKey: "fst.songs.sortMode")
    storage.set(true, forKey: "fst.songs.sortAscending")
    storage.set(scenario.hideShop, forKey: "fst.settings.hideShop")
    storage.set(try scenario.generalFilter.encoded(), forKey: SongGeneralFilter.storageKey)
    storage.set(try scenario.playerScoreFilter.encoded(),
                forKey: SongPlayerScoreFilter.storageKey)
    storage.set(scenario.invalidScoreFiltering, forKey: "fst.settings.filterInvalidScores")
    if scenario.invalidSavedFilter {
        storage.set(Data("invalid saved filter".utf8),
                    forKey: SongPlayerScoreFilter.storageKey)
    }
    if scenario.restorePlayerLoading {
        let selection = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
        {"accountId":"fixture-player-2","displayName":"Fixture Player 2"}
        """.utf8))
        let identity = try SelectedPlayerIdentity(searchResult: selection)
        storage.set(
            try JSONEncoder().encode(identity),
            forKey: SelectedPlayerIdentity.storageKey
        )
    }

    let transport = HostedShopTransport(
        scenario: scenario.shop, offers: fixtures.offers, catalogue: fixtures.catalogue,
        player: scenario.selectPlayer ? try hostedFilterPlayer() : nil
    )
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(
        factory: { client },
        selectionStorage: scenario.restorePlayerLoading ? storage : nil
    )
    if scenario.shop == .unavailable {
        await #expect(throws: FestivalAPIError.unavailable(retryAfter: nil)) {
            try await session.shop()
        }
        #expect(session.currentShop == nil && session.shopError != nil)
    } else {
        let feed = try await session.shop()
        #expect(feed.shop.count == (scenario.shop == .empty ? 0 : 2))
    }
    let loaded = try await session.catalog()
    #expect(loaded.catalog.count == 2)
    if scenario.selectPlayer {
        let selection = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
        {"accountId":"fixture-player-2","displayName":"Fixture Player 2"}
        """.utf8))
        try session.selectPlayer(selection, from: try await session.viewPlayer(selection))
        #expect(session.playerLoadState == .available)
    }
    if scenario.restorePlayerLoading {
        #expect(session.selectedPlayer?.accountId == "fixture-player-2")
        #expect(session.playerLoadState == .loading)
    }
    let payload = scenario.stale
        ? CatalogPayload(
            catalog: loaded.catalog, publicationId: nil,
            observedPublicationId: loaded.observedPublicationId, isStale: true
        ) : loaded
    let host = nativeHostedView(
        NavigationStack {
            SongsScreen(
                session: session, initialState: .loaded(payload),
                searchText: .constant(scenario.search),
                settledSearch: .constant(scenario.search),
                selectedInstrument: .constant(scenario.filter),
                isVisible: false, openShop: {}
            )
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark)
        .tint(BrandTokens.accentBlue),
        size: scenario.size
    )
    let window = nativeHostedWindow(host, size: scenario.size)
    defer { window.orderOut(nil) }
    #expect(!window.isVisible)
    let image: CGImage
    if scenario.restorePlayerLoading {
        image = try nativeHostedImage(host)
    } else {
        func hasSpinner(_ view: NSView) -> Bool {
            view is NSProgressIndicator || view.subviews.contains(where: hasSpinner)
        }
        image = try await nativeHostedSettle(host, animationGrace: .milliseconds(50)) {
            !hasSpinner(host)
        }
    }
    let scale = CGFloat(image.width) / scenario.size.width
    #expect((1...3).contains(scale))
    #expect(abs(CGFloat(image.height) / scenario.size.height - scale) < 0.02)
    #expect(nativeHostedControlPixels(image).bright > 20)
    // Sparse "No Results" states paint ~0.3% non-background; this guards against a
    // transparent capture (see `NativeHostedRoot`), not against a sparse state.
    assertRendersContent(
        host, image: image, minimumNonBackgroundFraction: 0.002, minimumInkFraction: 0.001
    )
    if scenario.restorePlayerLoading && scenario.generalFilter.shop.isActive {
        // Removing Songs' own inline search bar for native `.searchable` moved
        // every row up, invalidating the previous narrow band. The gold "Loading
        // public scores" freshness banner now sits above the row within the
        // first ~9% of the frame; skip it and keep only the first, red-bordered card
        // (Available in Item Shop keeps the gold New row below it).
        let rowBand = try #require(image.cropping(to: CGRect(
            x: 0, y: CGFloat(image.height) * 0.085,
            width: CGFloat(image.width), height: CGFloat(image.height) * 0.07
        ).integral))
        let accents = nativeHostedStatusPixels(rowBand)
        #expect(accents.red > 10 && accents.gold == 0)
    }
    if scenario.name == "grouped-shop", SongsScreen.usesSectionBar {
        // Issue #91: a Quick Links section title must keep its zero row insets and
        // clear backing like the A–Z titles. Wrapped by the anchor, the List dropped
        // them and the row grew to the default inset (first card at 33pt, not 25pt).
        let cardTop = try #require(hostedFirstRedRow(image, maxPoints: 40, scale: scale))
        #expect(cardTop < 29, "Leaving Tomorrow card starts at \(cardTop)pt")
    }
    let paths = await transport.recordedPaths()
    #expect(paths.contains("/api/songs"))
    #expect(paths.allSatisfy {
        $0 == "/api/shop" || $0 == "/api/songs"
            || (scenario.selectPlayer && $0 == "/api/player/fixture-player-2")
    })
    let screenshot = try nativeHostedPNG(
        image, filename: "songs-host-\(scenario.name).png",
        environment: "FST_SONGS_RENDER_OUT"
    )
    withExtendedLifetime(window) {}
    return (screenshot, nativeHostedStatusPixels(image))
}

/// Shop grouping, paused preferences, true empty/error, search and offline differ.
@MainActor
@Test func songsListPaintsShopAndSearchDependentStates() async throws {
    let fixtures = try shopFixtureBytes()
    let wide = CGSize(width: 820, height: 1180)
    let cases: [HostedSongsScenario] = [
        HostedSongsScenario(
            name: "grouped-shop", shop: .populated, mode: .shop, hideShop: false,
            search: "", filter: nil, stale: false, size: wide
        ),
        HostedSongsScenario(
            name: "shop-hidden", shop: .populated, mode: .shop, hideShop: true,
            search: "", filter: nil, stale: false, size: wide
        ),
        HostedSongsScenario(
            name: "shop-unavailable", shop: .unavailable, mode: .shop, hideShop: false,
            search: "", filter: nil, stale: false, size: wide
        ),
        HostedSongsScenario(
            name: "shop-empty", shop: .empty, mode: .shop, hideShop: false,
            search: "", filter: nil, stale: false, size: wide
        ),
        HostedSongsScenario(
            name: "no-results", shop: .populated, mode: .title, hideShop: false,
            search: "no-such-track", filter: nil, stale: false, size: wide
        ),
        HostedSongsScenario(
            name: "bass-chart", shop: .populated, mode: .title, hideShop: false,
            search: "", filter: .bass, stale: false, size: wide
        ),
        HostedSongsScenario(
            name: "last-seen-unverified", shop: .populated, mode: .title, hideShop: false,
            search: "", filter: nil, stale: true, size: wide
        ),
        HostedSongsScenario(
            name: "compact-grouped", shop: .populated, mode: .shop, hideShop: false,
            search: "", filter: nil, stale: false, size: CGSize(width: 390, height: 844)
        ),
        HostedSongsScenario(
            name: "filter-selected-default", shop: .populated, mode: .title,
            hideShop: false, search: "", filter: nil, stale: false,
            size: CGSize(width: 390, height: 844), selectPlayer: true
        ),
        HostedSongsScenario(
            name: "filter-available", shop: .populated, mode: .title,
            hideShop: false, search: "", filter: nil, stale: false,
            size: CGSize(width: 390, height: 844),
            generalFilter: SongGeneralFilter(shop: .availableOnly), selectPlayer: true
        ),
        HostedSongsScenario(
            name: "filter-restored-loading", shop: .populated, mode: .title,
            hideShop: false, search: "", filter: nil, stale: false,
            size: CGSize(width: 390, height: 844),
            generalFilter: SongGeneralFilter(shop: .availableOnly),
            restorePlayerLoading: true
        ),
        HostedSongsScenario(
            name: "filter-anonymous-unavailable", shop: .populated, mode: .title,
            hideShop: false, search: "", filter: nil, stale: false,
            size: CGSize(width: 390, height: 844),
            generalFilter: SongGeneralFilter(
                shop: SongShopFilter(available: false, unavailable: true)
            )
        ),
        HostedSongsScenario(
            name: "filter-anonymous-double-bass", shop: .populated, mode: .title,
            hideShop: false, search: "", filter: nil, stale: false,
            size: CGSize(width: 390, height: 844),
            generalFilter: SongGeneralFilter(doubleBassUnsupported: false)
        ),
        HostedSongsScenario(
            name: "filter-anonymous-default", shop: .populated, mode: .title,
            hideShop: false, search: "", filter: nil, stale: false,
            size: CGSize(width: 390, height: 844)
        ),
        HostedSongsScenario(
            name: "filter-hidden-paused", shop: .populated, mode: .title,
            hideShop: true, search: "", filter: nil, stale: false,
            size: CGSize(width: 390, height: 844),
            generalFilter: SongGeneralFilter(shop: .availableOnly), selectPlayer: true
        ),
        HostedSongsScenario(
            name: "filter-unavailable-paused", shop: .unavailable, mode: .title,
            hideShop: false, search: "", filter: nil, stale: false,
            size: CGSize(width: 390, height: 844),
            generalFilter: SongGeneralFilter(shop: .availableOnly), selectPlayer: true
        ),
        HostedSongsScenario(
            name: "filter-empty", shop: .empty, mode: .title,
            hideShop: false, search: "", filter: nil, stale: false,
            size: CGSize(width: 390, height: 844),
            generalFilter: SongGeneralFilter(shop: .availableOnly), selectPlayer: true
        ),
        HostedSongsScenario(
            name: "score-has-drums", shop: .populated, mode: .title,
            hideShop: false, search: "", filter: nil, stale: false,
            size: CGSize(width: 390, height: 844),
            playerScoreFilter: SongPlayerScoreFilter(hasScores: [.drums]),
            selectPlayer: true
        ),
        HostedSongsScenario(
            name: "score-missing-pro-lead", shop: .populated, mode: .title,
            hideShop: false, search: "", filter: nil, stale: false,
            size: CGSize(width: 390, height: 844),
            playerScoreFilter: SongPlayerScoreFilter(missingScores: [.proLead]),
            selectPlayer: true
        ),
        HostedSongsScenario(
            name: "score-paused-loading", shop: .populated, mode: .title,
            hideShop: false, search: "", filter: nil, stale: false,
            size: CGSize(width: 390, height: 844),
            playerScoreFilter: SongPlayerScoreFilter(hasScores: [.drums]),
            restorePlayerLoading: true
        ),
        HostedSongsScenario(
            name: "score-invalid-mode", shop: .populated, mode: .title,
            hideShop: false, search: "", filter: nil, stale: false,
            size: CGSize(width: 390, height: 844),
            playerScoreFilter: SongPlayerScoreFilter(hasScores: [.drums]),
            selectPlayer: true, invalidScoreFiltering: true
        ),
        HostedSongsScenario(
            name: "score-invalid-saved", shop: .populated, mode: .title,
            hideShop: false, search: "", filter: nil, stale: false,
            size: CGSize(width: 390, height: 844),
            selectPlayer: true, invalidSavedFilter: true
        ),
    ]
    var images: [String: Data] = [:]
    var fills: [String: (gold: Int, green: Int, red: Int)] = [:]
    for scenario in cases {
        let rendered = try await hostedSongsState(scenario, fixtures: fixtures)
        images[scenario.name] = rendered.data
        fills[scenario.name] = rendered.fills
    }
    #expect((fills["grouped-shop"]?.red ?? 0) > 10)
    #expect((fills["grouped-shop"]?.gold ?? 0) > 10)
    #expect(fills["shop-hidden"]?.red == 0)
    #expect(fills["shop-unavailable"]?.red == 0)
    #expect(fills["shop-empty"]?.red == 0)
    #expect(images["grouped-shop"] != images["shop-hidden"])
    #expect(images["shop-empty"] != images["shop-unavailable"])
    #expect(images["grouped-shop"] != images["no-results"])
    #expect(images["grouped-shop"] != images["bass-chart"])
    #expect(images["grouped-shop"] != images["last-seen-unverified"])
    // Item Shop and Double Bass filters apply without a selected player.
    #expect(images["filter-anonymous-unavailable"] != images["filter-anonymous-default"])
    #expect(images["filter-anonymous-double-bass"] != images["filter-anonymous-default"])
    #expect(images["filter-restored-loading"] != images["filter-anonymous-unavailable"])
    #expect(images["filter-hidden-paused"] != images["filter-selected-default"])
    #expect(images["filter-empty"] != images["filter-unavailable-paused"])
    #expect(images["score-has-drums"] != images["score-missing-pro-lead"])
    #expect(images["score-has-drums"] != images["score-paused-loading"])
    // Filter Invalid Scores applies score filters to effective scores instead of
    // pausing them (#613); every fixture score is valid, so nothing changes.
    #expect(images["score-has-drums"] == images["score-invalid-mode"])
    #expect(images["score-invalid-saved"] != images["filter-selected-default"])
}

/// New Shop and player data must not filter, sort or badge retained older Songs.
@MainActor
@Test func songsPauseShopDerivedRowsAcrossFailedPublicationRollover() async throws {
    let fixtures = try shopFixtureBytes()
    guard var oneOffer = try JSONSerialization.jsonObject(with: fixtures.offers)
            as? [String: Any],
          let entries = oneOffer["songs"] as? [[String: Any]],
          let pulse = entries.first,
          pulse["songId"] as? String == "fixture-pulse" else {
        throw FestivalAPIError.invalidShop
    }

    oneOffer["songs"] = [pulse]
    oneOffer["count"] = 1
    let transport = HostedShopTransport(
        scenario: .populated, offers: fixtures.offers, catalogue: fixtures.catalogue,
        player: try hostedFilterPlayer(), rolloverPlayer: try hostedRolloverPlayer(),
        rolloverOffers: try JSONSerialization.data(withJSONObject: oneOffer),
        failSongsAfterRollover: true
    )
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(factory: { client })
    let oldSongs = try await session.catalog()
    #expect(oldSongs.catalog.songs.count == 2)
    #expect(try await session.shop().shop.count == 2)
    let selection = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
    {"accountId":"fixture-player-2","displayName":"Fixture Player 2"}
    """.utf8))
    try session.selectPlayer(selection, from: try await session.viewPlayer(selection))
    #expect(session.selectedPlayerScoreObservation == 7)
    #expect(session.selectedPlayerScores["fixture-pulse"]?[.lead]?.score == 99_800)
    #expect(session.hasCurrentPlayerScores(forCatalogue: oldSongs.observedPublicationId))

    await transport.advancePublication()
    #expect(try await session.refreshPublication().publicationId == 8)
    #expect(session.currentShop == nil && session.playerLoadState == .loading)
    let newShop = try await session.shop()
    #expect(newShop.shop.count == 1 && newShop.observedPublicationId == 8)
    await session.refreshSelectedPlayer()
    #expect(session.playerLoadState == .available)
    #expect(session.selectedPlayerScoreObservation == 8)
    #expect(session.selectedPlayerScores["fixture-pulse"]?[.lead]?.score == 99_850)
    await #expect(throws: FestivalAPIError.unavailable(retryAfter: nil)) {
        try await session.catalog()
    }
    #expect(oldSongs.observedPublicationId == 7 && session.publicationId == 8)
    #expect(!session.hasCurrentPlayerScores(forCatalogue: oldSongs.observedPublicationId))
    let song = try #require(oldSongs.catalog.songs.first { $0.songId == "fixture-pulse" })
    var presentation = SongRowPresentation(
        song: song, instrument: .lead, session: session, profileChart: .lead,
        catalogueObservation: oldSongs.observedPublicationId, metadata: SongMetadataVisibility(),
        invalidScoreLeeway: nil, overThresholdCharts: [], showInstrumentIcons: true,
        visibleInstruments: [.lead], currentSeason: nil, isShopRow: false, fieldOrder: [.score]
    )
    guard case .pausedPlayer = presentation.profileContent else {
        Issue.record("A real row on the retained catalogue must keep showing the pause.")
        return
    }
    presentation.showsProfile = false
    if case .none = presentation.profileContent {} else {
        Issue.record("A guide row must not show the selected player's profile status.")
    }
    #expect(presentation.structuredScore == nil)
    #expect(!SongShopPublicationPolicy.matches(
        catalogue: oldSongs.observedPublicationId,
        shop: newShop.observedPublicationId,
        current: session.publicationId
    ))
    let paths = await transport.recordedGenerationPaths()
    #expect(paths.contains("8:/api/shop"))
    #expect(paths.contains("8:/api/player/fixture-player-2"))
    #expect(paths.contains("8:/api/songs"))

    let suiteName = "fst-songs-rollover-\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suiteName))
    defer { storage.removePersistentDomain(forName: suiteName) }
    // Real Liquid Glass rows do not reproduce through NSHostingView.cacheDisplay;
    // force the same deterministic fallback a person can pick in Settings.
    storage.set(true, forKey: "fst.accessibility.moreContrast")
    storage.set(try SongGeneralFilter(shop: .availableOnly).encoded(),
                forKey: SongGeneralFilter.storageKey)
    let scoreFilter = SongPlayerScoreFilter(hasScores: [.drums])
    storage.set(try scoreFilter.encoded(), forKey: SongPlayerScoreFilter.storageKey)
    storage.set(SongSortMode.shop.rawValue, forKey: "fst.songs.sortMode")
    #expect(try scoreFilter.filtered(
        oldSongs.catalog.songs, scoresBySong: session.selectedPlayerScores,
        visibleInstruments: Set(Instrument.allCases), selectedInstrument: nil
    ).map(\.songId) == ["fixture-pulse"])
    let size = CGSize(width: 820, height: 1180)
    let host = nativeHostedView(
        NavigationStack {
            SongsScreen(
                session: session, initialState: .loaded(oldSongs),
                initialRefreshError: "Fixture catalogue refresh returned HTTP 503",
                isVisible: false, openShop: {}
            )
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark)
        .tint(BrandTokens.accentBlue),
        size: size
    )
    let window = nativeHostedWindow(host, size: size)
    #expect(!window.isVisible)
    let image = try nativeHostedImage(host)
    #expect(nativeHostedControlPixels(image).bright > 20)
    // Stacked notices use gold; sample only the actual Song-card edge band.
    let rowEdges = try #require(image.cropping(to: CGRect(
        x: 0, y: CGFloat(image.height) * 0.40,
        width: CGFloat(image.width) * 0.06,
        height: CGFloat(image.height) * 0.14
    ).integral))
    let edgeColors = nativeHostedStatusPixels(rowEdges)
    #expect(edgeColors.gold == 0 && edgeColors.red == 0)
    let capture = try nativeHostedPNG(
        image, filename: "songs-host-rollover-shop-and-score-joins-paused.png",
        environment: "FST_SONGS_RENDER_OUT"
    )
    #expect(!capture.isEmpty)
    withExtendedLifetime(window) {}
}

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

/// Paint a real selected account's score freshness without issuing page-owned GETs.
///
/// - Parameters:
///   - session: Stored identity with loading, syncing, denied or available scores.
///   - catalog: Response-validated synthetic song list under publication seven.
///   - storage: Isolated Settings flags shared with the offscreen view.
///   - name: Deterministic private visual-state identifier.
/// - Returns: Native pixels and a measured readable warning/status accent.
/// - Throws: Missing AppKit List rows or evidence bytes.
@MainActor
private func selectedProfileSongs(
    session: FestivalSession, catalog: CatalogPayload,
    storage: UserDefaults, name: String
) throws -> (data: Data, fills: (gold: Int, green: Int, red: Int)) {
    let size = CGSize(width: 820, height: 1180)
    let host = nativeHostedView(
        NavigationStack {
            SongsScreen(
                session: session, initialState: .loaded(catalog), isVisible: false
            )
        }
        .defaultAppStorage(storage)
        .preferredColorScheme(.dark)
        .tint(BrandTokens.accentBlue),
        size: size
    )
    let window = nativeHostedWindow(host, size: size)
    #expect(!window.isVisible)
    let image = try nativeHostedImage(host)
    #expect(nativeHostedControlPixels(image).bright > 20)
    let bytes = try nativeHostedPNG(
        image, filename: "songs-profile-\(name).png",
        environment: "FST_SONGS_RENDER_OUT"
    )
    withExtendedLifetime(window) {}
    return (bytes, nativeHostedStatusPixels(image))
}

/// Identity-only restore, 202, 403 and recovery must never reuse stale score cards.
@MainActor
@Test func songsListPaintsSelectedProfileLoadingSyncFailureAndRecovery() async throws {
    let suiteName = "fst-songs-profile-host-\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suiteName))
    defer { storage.removePersistentDomain(forName: suiteName) }
    storage.set(true, forKey: "fst.settings.hideShop")
    storage.set(true, forKey: "fst.accessibility.lessTransparency")
    // Real Liquid Glass rows do not reproduce through NSHostingView.cacheDisplay;
    // force the same deterministic fallback a person can pick in Settings.
    storage.set(true, forKey: "fst.accessibility.moreContrast")
    let searchResult = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
    {"accountId":"fixture-player-1","displayName":"Fixture Player 1"}
    """.utf8))
    let identity = try SelectedPlayerIdentity(searchResult: searchResult)
    storage.set(try JSONEncoder().encode(identity), forKey: SelectedPlayerIdentity.storageKey)
    let transport = ProfileSelectionTransport()
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(factory: { client }, selectionStorage: storage)
    #expect(session.selectedPlayer?.accountId == searchResult.accountId)
    #expect(session.playerLoadState == .loading && session.selectedPlayerScores.isEmpty)

    let songs = try JSONDecoder().decode(
        SongsResponse.self, from: shopFixtureBytes().catalogue
    )
    try songs.validate()
    let catalog = CatalogPayload(
        catalog: songs, publicationId: 7, observedPublicationId: 7, isStale: false
    )
    let loading = try selectedProfileSongs(
        session: session, catalog: catalog, storage: storage, name: "loading"
    )
    await transport.syncNextProfile()
    await session.refreshSelectedPlayer()
    #expect(session.playerLoadState == .syncing && session.selectedPlayerScores.isEmpty)
    let syncing = try selectedProfileSongs(
        session: session, catalog: catalog, storage: storage, name: "syncing"
    )
    await transport.setDenied(true)
    await session.refreshSelectedPlayer()
    guard case .failed = session.playerLoadState else {
        Issue.record("Denied profile must not become an anonymous success")
        return
    }
    #expect(session.selectedPlayerScores.isEmpty)
    let denied = try selectedProfileSongs(
        session: session, catalog: catalog, storage: storage, name: "denied"
    )
    await transport.setDenied(false)
    await session.refreshSelectedPlayer()
    #expect(session.playerLoadState == .available)
    #expect(session.selectedPlayerScores["fixture-pulse"]?[.lead]?.score == 99_900)
    let recovered = try selectedProfileSongs(
        session: session, catalog: catalog, storage: storage, name: "available"
    )
    #expect(loading.data != syncing.data && syncing.data != denied.data)
    #expect(denied.data != recovered.data)
    #expect(denied.fills.gold > 10 && recovered.fills.green > 10)

    storage.set(Data("""
    {"accountId":"../other","displayName":"Unsafe"}
    """.utf8), forKey: SelectedPlayerIdentity.storageKey)
    let invalid = FestivalSession(
        factory: { throw FestivalAPIError.invalidResource }, selectionStorage: storage
    )
    #expect(invalid.selectedPlayer == nil)
    #expect(invalid.playerError == FestivalAPIError.invalidSelectedProfile.localizedDescription)
    let rejected = try selectedProfileSongs(
        session: invalid, catalog: catalog, storage: storage, name: "identity-rejected"
    )
    #expect(rejected.fills.gold > 10)
    #expect(rejected.data != loading.data)
}
#endif
