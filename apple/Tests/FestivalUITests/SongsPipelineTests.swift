import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

private actor PrimeArtworkCountingTransport: HTTPTransport {
    private(set) var requests = 0

    func send(_ request: URLRequest) async throws -> HTTPResult {
        requests += 1
        throw FestivalAPIError.invalidResource
    }

    func requestCount() -> Int { requests }
}

private actor WarmArtworkTransport: HTTPTransport {
    private let data: Data
    private var requests = 0
    private var continuation: CheckedContinuation<HTTPResult, Error>?
    private var waiting: CheckedContinuation<Void, Never>?

    init(data: Data) {
        self.data = data
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        requests += 1
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.continuation = continuation
                waiting?.resume()
                waiting = nil
            }
        } onCancel: {
            Task { await self.cancel() }
        }
    }

    private func cancel() {
        continuation?.resume(throwing: CancellationError())
        continuation = nil
    }

    func waitForRequest() async {
        if continuation != nil { return }
        await withCheckedContinuation { waiting = $0 }
    }

    func release() {
        continuation?.resume(returning: HTTPResult(
            status: 200, data: data,
            headers: ["Content-Type": "image/png"]
        ))
        continuation = nil
    }

    func requestCount() -> Int { requests }
}

private actor SongsPipelineFilterTransport: HTTPTransport {
    enum Player: Sendable { case available, unsupported, explicit, noFallback, syncing, denied }
    private var player = Player.available

    func setPlayer(_ value: Player) { player = value }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        let headers = ["X-FST-Publication-Id": "7"]
        switch request.url?.path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/songs":
            return HTTPResult(status: 200, data: Data("""
            {"count":2,"songs":[
              {"songId":"pulse","title":"Pulse","artist":"Fixture","difficulty":{"guitar":2,"drums":2},
               "maxScores":{"Solo_Guitar":100000,"Solo_Drums":100000}},
              {"songId":"orbit","title":"Orbit","artist":"Fixture","difficulty":{"guitar":3,"drums":3},
               "maxScores":{"Solo_Guitar":100000,"Solo_Drums":100000}}]}
            """.utf8), headers: headers)
        case "/api/shop":
            return HTTPResult(status: 200, data: Data("""
            {"count":1,"songs":[{"songId":"pulse","title":"Pulse","artist":"Fixture",
              "shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/pulse","isNew":true,"leavingTomorrow":false}]}
            """.utf8), headers: headers)
        case "/api/player/fixture-player":
            switch player {
            case .denied: return HTTPResult(status: 403, data: Data())
            case .syncing:
                return HTTPResult(status: 202, data: Data("""
                {"accountId":"fixture-player","displayName":"Fixture Player","status":"syncing",
                 "notYetPublished":true,"totalScores":0,"scores":[]}
                """.utf8), headers: headers)
            case .available:
                return HTTPResult(status: 200, data: Data("""
                {"accountId":"fixture-player","displayName":"Fixture Player","totalScores":1,"scores":[
                  {"si":"pulse","ins":"01","sc":99900,"fc":true,"rk":1,"te":26}]}
                """.utf8), headers: headers)
            case .unsupported, .explicit, .noFallback:
                let variant = switch player {
                case .explicit: #"{"sc":99500,"fc":false,"ml":0.5}"#
                case .noFallback: #"{"sc":99500,"ml":3}"#
                default: #"{"sc":99500,"ml":0.5}"#
                }
                return HTTPResult(status: 200, data: Data("""
                {"accountId":"fixture-player","displayName":"Fixture Player","totalScores":1,"scores":[
                  {"si":"pulse","ins":"01","sc":120000,"fc":true,"ml":3,"vs":[\(variant)]}]}
                """.utf8), headers: headers)
            }
        default: throw FestivalAPIError.invalidResource
        }
    }
}

/// The Songs decisions shared by the native surfaces (``SongsPipeline``,
/// ``SongProfileSummaryText``): saved-settings defaults and the profile summary's words.
@MainActor
@Suite
struct SongsPipelineTests {
    private func artworkFixture() throws -> Data {
        try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
        ))
    }

    @Test(.timeLimit(.minutes(1)))
    func primeFirstArtworkUsesOnlyLocalBytesWithinTheCap() async throws {
        let transport = PrimeArtworkCountingTransport()
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!,
            transport: transport
        )
        let artwork = ArtworkCache(transport: transport)
        let session = FestivalSession(factory: { client }, artwork: artwork)
        let data = Data("""
        {
          "count": 1,
          "songs": [{
            "songId": "prime",
            "title": "Prime",
            "artist": "Fixture",
            "albumArt": "https://cdn2.unrealengine.com/prime.png"
          }]
        }
        """.utf8)
        let payload = CatalogPayload(
            catalog: try JSONDecoder().decode(SongsResponse.self, from: data),
            publicationId: 1,
            observedPublicationId: 1,
            isStale: false
        )
        await SongsPipeline.primeFirstArtwork(
            for: payload, session: session, instrument: nil,
            settings: SongsSettings()
        )

        #expect(await transport.requestCount() == 0)
    }

    @Test func warmFirstArtworkStartsTileKeyedLoadsTheTileJoins() async throws {
        let transport = WarmArtworkTransport(data: try artworkFixture())
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!,
            transport: transport
        )
        let session = FestivalSession(
            factory: { client },
            artwork: ArtworkCache(transport: transport, wallTimeoutOverride: 300)
        )
        let raw = "/__fixture__/art/warm.png"

        SongsPipeline.warmFirstArtwork(
            raws: [raw], session: session, sceneForeground: true
        )
        await transport.waitForRequest()
        let visible = Task {
            try await session.preparedArtwork(
                raw: raw, maxPixels: ArtworkTile.decodedEdge(for: 44)
            )
        }
        await Task.yield()
        await transport.release()

        #expect(try await visible.value.image.width > 0)
        #expect(await transport.requestCount() == 1)
    }

    @Test func warmFirstArtworkDoesNotDelayReveal() async throws {
        let transport = WarmArtworkTransport(data: try artworkFixture())
        let client = try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!,
            transport: transport
        )
        let session = FestivalSession(
            factory: { client },
            artwork: ArtworkCache(transport: transport, wallTimeoutOverride: 300)
        )
        let started = ContinuousClock.now

        SongsPipeline.warmFirstArtwork(
            raws: ["/__fixture__/art/nonblocking.png"],
            session: session, sceneForeground: true
        )

        #expect(ContinuousClock.now - started < .milliseconds(500))
        await transport.waitForRequest()
        await transport.release()
    }

    /// A private defaults store, emptied for each test.
    private func store() -> UserDefaults {
        let name = "fst.tests.songs-pipeline.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func settingsDefaultToTitleAscendingWithEverythingVisible() {
        let settings = SongsSettings.load(from: store())
        #expect(settings.sortMode == .title)
        #expect(settings.sortAscending)
        #expect(!settings.hideShop)
        #expect(settings.showInstrumentIcons)
        #expect(settings.metadata == SongMetadataVisibility())
        #expect(settings.leeway == 1.0)
    }

    @Test func settingsReadTheKeysSongsScreenDeclares() {
        let defaults = store()
        defaults.set("year", forKey: "fst.songs.sortMode")
        defaults.set(false, forKey: "fst.songs.sortAscending")
        defaults.set(true, forKey: "fst.settings.hideShop")
        defaults.set(false, forKey: "fst.settings.metadataScore")
        defaults.set(1.4, forKey: "fst.settings.leeway")
        let settings = SongsSettings.load(from: defaults)
        #expect(settings.sortMode == .year)
        #expect(!settings.sortAscending)
        #expect(settings.hideShop)
        #expect(!settings.metadata.score)
        #expect(settings.metadata.percentage)
        #expect(settings.leeway == 1.4)
    }

    @Test func unreadableSortModeFallsBackToTitle() {
        let defaults = store()
        defaults.set("not-a-mode", forKey: "fst.songs.sortMode")
        #expect(SongsSettings.load(from: defaults).sortMode == .title)
    }

    @Test func summaryNamesEachLoadState() {
        let json = Data(#"{"accountId":"fixture-player-1","displayName":"Fixture Player 1"}"#.utf8)
        let player = try! JSONDecoder().decode(SelectedPlayerIdentity.self, from: json)
        func line(_ state: SelectedPlayerLoadState, chart: Instrument? = .lead, available: Bool = true) -> SongProfileSummaryText.Line? {
            SongProfileSummaryText.line(
                player: player, chart: chart, chartAvailable: available, score: nil, state: state,
                visibility: SongMetadataVisibility()
            )
        }
        #expect(line(.loading)?.text == "Loading Fixture Player 1's scores")
        #expect(line(.syncing)?.symbol == "arrow.triangle.2.circlepath")
        #expect(line(.failed(.other(message: "offline")))?.gold == true)
        #expect(line(.none)?.text == "Selected player scores are not loaded")
        #expect(line(.available, available: false) == nil)
        #expect(line(.available) == nil)
        #expect(line(.available, chart: nil)?.text == "No visible instrument in Settings")
        #expect(line(.available, chart: nil)?.gold == true)
    }

    @Test func noGroupsWithoutSectionsOfAKind() {
        #expect(SongsPipeline.listGroups(indexSections: nil, shopSections: nil, durationSections: nil, yearSections: nil) == nil)
    }

    @Test func catalogueSortModesAddPlayerModesOnlyForASelectedPlayer() {
        #expect(SongsPipeline.catalogueSortModes(hasPlayer: false) == SongSortMode.catalogueModes)
        #expect(SongsPipeline.catalogueSortModes(hasPlayer: true)
                == SongSortMode.catalogueModes + SongSortMode.playerModes)
    }

    @Test func instrumentSortModesFollowMetadataVisibilityAndContext() {
        #expect(SongsPipeline.instrumentSortModes(
            metadata: .init(), hasInstrument: true, hasPlayer: true
        ) == [
            .score, .percentage, .percentile, .stars, .season, .intensity, .difficulty,
            .maxDistance, .maxScoreDiff,
        ])
        let visible = SongMetadataVisibility(
            score: false, percentage: true, percentile: false, season: true,
            intensity: false, difficulty: true, stars: false, lastPlayed: false
        )
        #expect(SongsPipeline.instrumentSortModes(
            metadata: visible, hasInstrument: true, hasPlayer: true
        ) == [.percentage, .season, .difficulty, .maxDistance, .maxScoreDiff])
        #expect(SongsPipeline.instrumentSortModes(
            metadata: .init(), hasInstrument: false, hasPlayer: true
        ).isEmpty)
        #expect(SongsPipeline.instrumentSortModes(
            metadata: .init(), hasInstrument: true, hasPlayer: false
        ).isEmpty)
        let hidden = SongMetadataVisibility(
            score: false, percentage: false, percentile: false, season: false,
            intensity: false, difficulty: false, stars: false, lastPlayed: false
        )
        #expect(SongsPipeline.instrumentSortModes(
            metadata: hidden, hasInstrument: true, hasPlayer: true
        ) == [.maxDistance, .maxScoreDiff])
    }

    @Test func loadingProjectsOnlyDeterministicSortFallbacks() throws {
        let player = try JSONDecoder().decode(
            SelectedPlayerIdentity.self,
            from: Data(#"{"accountId":"fixture-player","displayName":"Fixture Player"}"#.utf8)
        )
        let anonymous = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let selected = FestivalSession(
            factory: { throw FestivalAPIError.invalidResource }, debugSelectedPlayer: player
        )
        func check(
            _ mode: SongSortMode, player: Bool = false, instrument: Instrument? = nil,
            visible: Set<Instrument> = [.lead], hideShop: Bool = false,
            expected: SongSortMode
        ) {
            var settings = SongsSettings()
            settings.sortMode = mode
            settings.hideShop = hideShop
            let pipeline = SongsPipeline(
                session: player ? selected : anonymous, payload: nil,
                settings: settings, instrument: instrument, visibleInstruments: visible
            )
            #expect(pipeline.projectedSortMode == expected)
            #expect(pipeline.reservesIndexColumn == (expected == .title || expected == .artist))
        }
        check(.title, expected: .title)
        check(.artist, expected: .artist)
        check(.year, expected: .year)
        check(.duration, expected: .duration)
        check(.shop, hideShop: true, expected: .title)
        check(.shop, expected: .shop)
        for mode: SongSortMode in [.hasFC, .lastPlayed] {
            check(mode, expected: .title)
            check(mode, player: true, visible: [], expected: .title)
            check(mode, player: true, expected: mode)
        }
        check(.score, instrument: .lead, expected: .title)
        check(.score, player: true, expected: .title)
        check(.score, player: true, instrument: .lead, expected: .score)
    }

    @Test func scoreSortsPauseWithoutCurrentScoresButIntensityDoesNot() throws {
        let player = try JSONDecoder().decode(SelectedPlayerIdentity.self, from: Data("""
        {"accountId":"fixture-pause","displayName":"Fixture Pause"}
        """.utf8))
        let catalogue = try JSONDecoder().decode(SongsResponse.self, from: Data("""
        {"count":1,"currentSeason":9,"songs":[
          {"songId":"pause","title":"Pause","artist":"Fixture","difficulty":{"guitar":2}}
        ]}
        """.utf8))
        let payload = CatalogPayload(
            catalog: catalogue, publicationId: 7,
            observedPublicationId: 7, isStale: false
        )
        let session = FestivalSession(
            factory: { throw FestivalAPIError.invalidResource },
            debugSelectedPlayer: player
        )
        for mode: SongSortMode in [.hasFC, .lastPlayed, .maxDistance] {
            var settings = SongsSettings()
            settings.sortMode = mode
            let pipeline = SongsPipeline(
                session: session, payload: payload, settings: settings,
                instrument: mode.needsChart ? .lead : nil,
                visibleInstruments: [.lead]
            )
            #expect(pipeline.sortPausedMessage?.contains(mode.label) == true)
            #expect(pipeline.effectiveSortMode == .title)
        }
        var intensity = SongsSettings()
        intensity.sortMode = .intensity
        let pipeline = SongsPipeline(
            session: session, payload: payload, settings: intensity,
            instrument: .lead, visibleInstruments: [.lead]
        )
        #expect(pipeline.sortPausedMessage == nil)
        #expect(pipeline.effectiveSortMode == .intensity)
    }

    @Test func scoreChecksPauseOnLoading202403AndMismatchWithoutPausingPublicShop() async throws {
        let transport = SongsPipelineFilterTransport()
        let origin = try #require(URL(string: "http://127.0.0.1:8181"))
        let api = try FestivalAPI(baseURL: origin, transport: transport)
        let player = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: "fixture-player", displayName: "Fixture Player"))
        let session = FestivalSession(factory: { api }, selectionStorage: nil, debugSelectedPlayer: player)
        let payload = try await session.catalog()
        _ = try await session.shop()
        var settings = SongsSettings()
        settings.generalFilterData = try SongGeneralFilter(shop: .availableOnly).encoded()
        settings.playerScoreFilterData = try SongPlayerScoreFilter(hasFCs: [.lead]).encoded()
        func pipeline(_ payload: CatalogPayload = payload) -> SongsPipeline {
            SongsPipeline(session: session, payload: payload, settings: settings, instrument: nil, visibleInstruments: [.lead])
        }
        func expectPaused() throws {
            let current = pipeline()
            #expect(!current.scoreFilterAvailable)
            #expect(!current.effectivePlayerScoreFilter.isActive)
            #expect(current.playerScoreFilterPausedMessage?.contains("Player score filters paused until player scores match these songs") == true)
            #expect(current.disclosures(refreshFailure: nil, shopRefreshFailure: nil).contains { disclosure in
                if case let .freshness(message, _, identifier) = disclosure {
                    return identifier == "fst.songs.score-filter-paused" && message.contains("Player score filters paused")
                }
                return false
            })
            #expect(current.shopFilterPausedMessage == nil)
            #expect(try current.visibleSongs(in: payload, search: "").get().map(\.songId) == ["pulse"])
        }
        try expectPaused()
        await transport.setPlayer(.syncing)
        await session.refreshSelectedPlayer()
        #expect(session.playerLoadState == .syncing)
        try expectPaused()
        await transport.setPlayer(.denied)
        await session.refreshSelectedPlayer()
        if case .failed = session.playerLoadState {} else { Issue.record("403 did not fail the selected player") }
        try expectPaused()
        await transport.setPlayer(.available)
        await session.refreshSelectedPlayer()
        #expect(session.hasCurrentPlayerScores(forCatalogue: payload.observedPublicationId))
        #expect(pipeline().playerScoreFilterPausedMessage == nil)
        #expect(try pipeline().visibleSongs(in: payload, search: "").get().map(\.songId) == ["pulse"])
        let mismatch = CatalogPayload(catalog: payload.catalog, publicationId: 8, observedPublicationId: 8, isStale: false)
        #expect(pipeline(mismatch).playerScoreFilterPausedMessage?.contains("Player score filters paused") == true)
        #expect(!pipeline(mismatch).effectivePlayerScoreFilter.isActive)
        #expect(try pipeline(mismatch).visibleSongs(in: mismatch, search: "").get().count == 2)
        let hidden = SongsPipeline(session: session, payload: payload, settings: settings, instrument: nil, visibleInstruments: [.bass])
        #expect(hidden.playerScoreFilterPausedMessage?.contains("charts are hidden in Settings") == true)
        #expect(hidden.shopFilterPausedMessage == nil)
        var inert = settings
        inert.playerScoreFilterData = try SongPlayerScoreFilter(overThreshold: [.lead]).encoded()
        inert.filterInvalidScores = false
        let inactive = SongsPipeline(session: session, payload: payload, settings: inert, instrument: nil, visibleInstruments: [.bass])
        #expect(inactive.playerScoreFilterPausedMessage == nil)
        #expect(!inactive.hiddenPlayerScoreChecks)
    }

    @Test func unsupportedFallbackFullComboPausesOnlyApplicableFCPredicatesAndPreservesShop() async throws {
        let transport = SongsPipelineFilterTransport()
        let origin = try #require(URL(string: "http://127.0.0.1:8181"))
        let api = try FestivalAPI(baseURL: origin, transport: transport)
        let player = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: "fixture-player", displayName: "Fixture Player"))
        let session = FestivalSession(factory: { api }, selectionStorage: nil, debugSelectedPlayer: player)
        let payload = try await session.catalog()
        _ = try await session.shop()
        await transport.setPlayer(.unsupported)
        await session.refreshSelectedPlayer()
        #expect(session.hasCurrentPlayerScores(forCatalogue: payload.observedPublicationId))

        var savedSettings = SongsSettings()
        savedSettings.filterInvalidScores = true
        savedSettings.generalFilterData = try SongGeneralFilter(shop: .availableOnly).encoded()
        func pipeline(
            _ filter: SongPlayerScoreFilter, instrument: Instrument? = nil,
            visible: Set<Instrument> = [.lead, .drums], settings: SongsSettings? = nil
        ) throws -> SongsPipeline {
            var settings = settings ?? savedSettings
            settings.playerScoreFilterData = try filter.encoded()
            return SongsPipeline(
                session: session, payload: payload, settings: settings,
                instrument: instrument, visibleInstruments: visible
            )
        }

        for filter in [SongPlayerScoreFilter(hasFCs: [.lead]), SongPlayerScoreFilter(missingFCs: [.lead])] {
            let current = try pipeline(filter)
            #expect(current.scoreFilterAvailable)
            #expect(current.playerScoreFilterPausedMessage?.contains("full-combo data is available for a valid score") == true)
            #expect(!current.effectivePlayerScoreFilter.isActive)
            #expect(current.playerScoreIndex(songs: payload.catalog.songs)["pulse"]?[.lead]?.isFullCombo == nil)
            #expect(current.disclosures(refreshFailure: nil, shopRefreshFailure: nil).contains {
                if case let .freshness(message, _, identifier) = $0 {
                    return identifier == "fst.songs.score-filter-paused" && message.contains("full-combo")
                }
                return false
            })
            #expect(current.shopFilterPausedMessage == nil)
            #expect(try current.visibleSongs(in: payload, search: "").get().map(\.songId) == ["pulse"])
            #expect(try pipeline(filter, instrument: .drums).playerScoreFilterPausedMessage == nil)
            #expect(try pipeline(filter, visible: [.drums]).playerScoreFilterPausedMessage?.contains("charts are hidden") == true)
            var off = savedSettings
            off.filterInvalidScores = false
            let raw = try pipeline(filter, settings: off)
            #expect(raw.playerScoreFilterPausedMessage == nil)
            #expect(raw.effectivePlayerScoreFilter == filter)
            #expect(raw.playerScoreIndex(songs: payload.catalog.songs)["pulse"]?[.lead]?.isFullCombo == true)
        }

        let scoreOnly = try pipeline(SongPlayerScoreFilter(hasScores: [.lead]))
        #expect(scoreOnly.playerScoreFilterPausedMessage == nil)
        #expect(scoreOnly.effectivePlayerScoreFilter.isActive)
        #expect(try scoreOnly.visibleSongs(in: payload, search: "").get().map(\.songId) == ["pulse"])
        let unrelatedFC = try pipeline(SongPlayerScoreFilter(hasFCs: [.drums]))
        #expect(unrelatedFC.playerScoreFilterPausedMessage == nil)
        #expect(try unrelatedFC.visibleSongs(in: payload, search: "").get().isEmpty)
        let over = try pipeline(SongPlayerScoreFilter(hasFCs: [.lead], overThreshold: [.lead]))
        #expect(over.playerScoreFilterPausedMessage == nil)
        #expect(try over.visibleSongs(in: payload, search: "").get().map(\.songId) == ["pulse"])

        await transport.setPlayer(.explicit)
        await session.refreshSelectedPlayer()
        let explicit = try pipeline(SongPlayerScoreFilter(hasFCs: [.lead]))
        #expect(explicit.playerScoreFilterPausedMessage == nil)
        #expect(explicit.playerScoreIndex(songs: payload.catalog.songs)["pulse"]?[.lead]?.isFullCombo == false)
        #expect(try explicit.visibleSongs(in: payload, search: "").get().isEmpty)
        let missing = try pipeline(SongPlayerScoreFilter(missingFCs: [.lead]))
        #expect(missing.playerScoreFilterPausedMessage == nil)
        #expect(try missing.visibleSongs(in: payload, search: "").get().map(\.songId) == ["pulse"])

        await transport.setPlayer(.noFallback)
        await session.refreshSelectedPlayer()
        let dropped = try pipeline(SongPlayerScoreFilter(missingFCs: [.lead]))
        #expect(dropped.playerScoreFilterPausedMessage == nil)
        #expect(dropped.playerScoreIndex(songs: payload.catalog.songs)["pulse"] == nil)
        #expect(try dropped.visibleSongs(in: payload, search: "").get().map(\.songId) == ["pulse"])
    }

    @Test func indexSectionsBecomeScrubberGroups() throws {
        let sections = [SongSection(id: 0, label: "A", songs: []), SongSection(id: 1, label: "B", songs: [])]
        let groups = try #require(SongsPipeline.listGroups(indexSections: sections, shopSections: nil, durationSections: nil, yearSections: nil))
        #expect(groups.map(\.label) == ["A", "B"])
        #expect(groups.map(\.accessibilityID) == ["fst.songs.section.0", "fst.songs.section.1"])
        #expect(groups.allSatisfy { $0.quickLink == nil })
    }
}
