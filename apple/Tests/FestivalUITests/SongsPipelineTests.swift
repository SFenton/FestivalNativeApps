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

/// The Songs decisions shared by the SwiftUI page and the UIKit port (``SongsPipeline``,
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

    /// Scores that have not arrived yet give title order without a transient notice; only a
    /// paused publication or a hidden instrument explains itself.
    @Test func scoreSortsFallBackQuietlyWithoutCurrentScoresButIntensityDoesNot() throws {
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
            #expect(pipeline.sortPausedMessage == nil)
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

    @Test func searchQueriesTheWholeCatalogueDespiteActiveFilters() throws {
        let catalogue = try JSONDecoder().decode(SongsResponse.self, from: Data("""
        {"count":2,"currentSeason":9,"songs":[
          {"songId":"old","title":"Old Anthem","artist":"Fixture","year":2005},
          {"songId":"new","title":"New Anthem","artist":"Fixture","year":2024}
        ]}
        """.utf8))
        let payload = CatalogPayload(
            catalog: catalogue, publicationId: 7,
            observedPublicationId: 7, isStale: false
        )
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        var settings = SongsSettings()
        settings.generalFilterData = try SongGeneralFilter(excludedDecades: [2000]).encoded()
        let pipeline = SongsPipeline(
            session: session, payload: payload, settings: settings,
            instrument: nil, visibleInstruments: [.lead]
        )
        // No query: the excluded decade narrows the list as before.
        #expect(try pipeline.visibleSongs(in: payload, search: "").get().map(\.songId) == ["new"])
        // A whitespace-only query is still no query, so the filter applies.
        #expect(try pipeline.visibleSongs(in: payload, search: "   ").get().map(\.songId) == ["new"])
        // A separator-only query matches everything, so the filter still applies.
        #expect(try pipeline.visibleSongs(in: payload, search: "-").get().map(\.songId) == ["new"])
        // An active query searches the whole catalogue (owner, 2026-12-26): the
        // excluded 2000s song is findable even while the filter hides it.
        #expect(try pipeline.visibleSongs(in: payload, search: "Old Anthem").get().map(\.songId) == ["old"])
        // A query that also matches a visible song returns both, unfiltered.
        #expect(try pipeline.visibleSongs(in: payload, search: "Anthem").get().map(\.songId) == ["new", "old"])
    }

    @Test func indexSectionsBecomeScrubberGroups() throws {
        let sections = [SongSection(id: 0, label: "A", songs: []), SongSection(id: 1, label: "B", songs: [])]
        let groups = try #require(SongsPipeline.listGroups(indexSections: sections, shopSections: nil, durationSections: nil, yearSections: nil))
        #expect(groups.map(\.label) == ["A", "B"])
        #expect(groups.map(\.accessibilityID) == ["fst.songs.section.0", "fst.songs.section.1"])
        #expect(groups.allSatisfy { $0.quickLink == nil })
    }
}
