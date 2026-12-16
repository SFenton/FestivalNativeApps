import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

private struct VisibleInputsUnusedTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        throw FestivalAPIError.invalidResource
    }
}

private struct VisibleShopTransport: HTTPTransport {
    let isNew: Bool
    let lastUpdated: String

    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/publication":
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "contractVersion": 1,
                  "publicationId": 7,
                  "publishedScrapeId": 42,
                  "readyForPinning": false,
                  "pinningEnabled": false,
                  "unreadySurfaces": []
                }
                """.utf8)
            )
        case "/api/shop":
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "count": 1,
                  "lastUpdated": "\(lastUpdated)",
                  "songs": [{
                    "songId": "fixture-orbit",
                    "title": "Fixture Orbit",
                    "artist": "Fixture",
                    "shopUrl": "https://www.fortnite.com/item-shop/jam-tracks/fixture-orbit",
                    "leavingTomorrow": false,
                    "isNew": \(isNew)
                  }]
                }
                """.utf8)
            )
        default:
            throw FestivalAPIError.invalidResource
        }
    }
}

@MainActor
private func visibleInputsSession(
    player: SelectedPlayerIdentity? = nil,
    band: SelectedBandIdentity? = nil
) throws -> FestivalSession {
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:1")!,
        transport: VisibleInputsUnusedTransport()
    )
    return FestivalSession(
        factory: { client },
        debugSelectedPlayer: player,
        debugSelectedBand: band
    )
}

private func visibleInputsSong(
    title: String = "Fixture Orbit",
    sig: String? = "Guitar",
    maxScore: Int? = 100_000,
    pathGeneration: String? = "paths-7",
    populationTiers: SongPopulationTierTable? = nil
) -> Song {
    Song(
        songId: "fixture-orbit",
        title: title,
        artist: "Fixture",
        album: "Album",
        year: 2026,
        durationSeconds: 180,
        albumArt: "/__fixture__/art/orbit.png",
        difficulty: SongDifficulty(
            guitar: 3, bass: nil, drums: nil, vocals: nil,
            proGuitar: nil, proBass: nil, proDrums: nil,
            proCymbals: nil, proVocals: nil
        ),
        pathArtifactGenerationId: pathGeneration,
        sig: sig,
        maxScores: maxScore.map { ["Solo_Guitar": $0] },
        doubleBassSupported: true,
        populationTiers: populationTiers
    )
}

private func visibleInputsPayload(
    _ song: Song, observedPublicationId: Int = 7
) -> CatalogPayload {
    CatalogPayload(
        catalog: SongsResponse(count: 1, currentSeason: 4, songs: [song]),
        publicationId: nil,
        observedPublicationId: observedPublicationId,
        isStale: false
    )
}

@Suite("SongsVisibleInputs")
struct SongsVisibleInputsTests {
    @Test @MainActor
    func ignoresOnlyProvenanceAndPathArtifactGeneration() throws {
        let session = try visibleInputsSession()
        let old = visibleInputsPayload(visibleInputsSong())
        let next = visibleInputsPayload(
            visibleInputsSong(pathGeneration: "paths-9"),
            observedPublicationId: 9
        )
        let settings = SongsSettings()
        let oldInputs = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: session, payload: old, settings: settings,
                instrument: nil, visibleInstruments: Set(Instrument.allCases)
            ),
            payload: old
        )
        let nextInputs = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: session, payload: next, settings: settings,
                instrument: nil, visibleInstruments: Set(Instrument.allCases)
            ),
            payload: next
        )
        #expect(oldInputs == nextInputs)
    }

    @Test @MainActor
    func keyboardIconDependsOnTheInstrumentIconSetting() throws {
        let session = try visibleInputsSession()
        let guitar = visibleInputsPayload(visibleInputsSong(sig: "Guitar"))
        let keyboard = visibleInputsPayload(visibleInputsSong(sig: "Keyboard"))
        for shown in [false, true] {
            var settings = SongsSettings()
            settings.showInstrumentIcons = shown
            let first = SongsVisibleInputs.make(
                pipeline: SongsPipeline(
                    session: session, payload: guitar, settings: settings,
                    instrument: nil, visibleInstruments: Set(Instrument.allCases)
                ),
                payload: guitar
            )
            let second = SongsVisibleInputs.make(
                pipeline: SongsPipeline(
                    session: session, payload: keyboard, settings: settings,
                    instrument: nil, visibleInstruments: Set(Instrument.allCases)
                ),
                payload: keyboard
            )
            #expect((first == second) == !shown)
        }
    }

    @Test @MainActor
    func maxScoresOnlyMatterWhenSongsCanUseThem() throws {
        let session = try visibleInputsSession()
        let firstPayload = visibleInputsPayload(visibleInputsSong(maxScore: 100_000))
        let secondPayload = visibleInputsPayload(visibleInputsSong(maxScore: 200_000))
        var titleSettings = SongsSettings()
        titleSettings.sortMode = .title
        let anonymousFirst = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: session, payload: firstPayload, settings: titleSettings,
                instrument: nil, visibleInstruments: Set(Instrument.allCases)
            ),
            payload: firstPayload
        )
        let anonymousSecond = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: session, payload: secondPayload, settings: titleSettings,
                instrument: nil, visibleInstruments: Set(Instrument.allCases)
            ),
            payload: secondPayload
        )
        #expect(anonymousFirst == anonymousSecond)

        let player = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(
            accountId: "fixture-player", displayName: "Fixture Player"
        ))
        let selected = try visibleInputsSession(player: player)
        var invalidSettings = titleSettings
        invalidSettings.filterInvalidScores = true
        let withLeeway = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: selected, payload: firstPayload, settings: invalidSettings,
                instrument: nil, visibleInstruments: Set(Instrument.allCases)
            ),
            payload: firstPayload
        )
        let changedMaximum = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: selected, payload: secondPayload, settings: invalidSettings,
                instrument: nil, visibleInstruments: Set(Instrument.allCases)
            ),
            payload: secondPayload
        )
        #expect(withLeeway != changedMaximum)
    }

    @Test @MainActor
    func frozenRenderedInputsDetectAVisibleLiveMutation() async throws {
        let session = try visibleInputsSession()
        let old = visibleInputsPayload(visibleInputsSong())
        #expect(await session.acceptSyncedCatalog(old))
        let settings = SongsSettings()
        let rendered = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: session, payload: old, settings: settings,
                instrument: nil, visibleInstruments: Set(Instrument.allCases)
            ),
            payload: old
        )
        let changed = visibleInputsPayload(visibleInputsSong(title: "Fixture Orbit (v8)"))
        #expect(await session.acceptSyncedCatalog(changed))
        let live = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: session,
                payload: session.committedCatalogPayload,
                settings: settings,
                instrument: nil,
                visibleInstruments: Set(Instrument.allCases)
            ),
            payload: try #require(session.committedCatalogPayload)
        )
        #expect(rendered != live)
    }

    @Test @MainActor
    func selectedIdentityAndLoadStateAreVisibleInputs() throws {
        let player = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(
            accountId: "fixture-player", displayName: "Fixture Player"
        ))
        let session = try visibleInputsSession(player: player)
        let payload = visibleInputsPayload(visibleInputsSong())
        let selected = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: session, payload: payload, settings: SongsSettings(),
                instrument: nil, visibleInstruments: Set(Instrument.allCases)
            ),
            payload: payload
        )
        session.deselectPlayer()
        let anonymous = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: session, payload: payload, settings: SongsSettings(),
                instrument: nil, visibleInstruments: Set(Instrument.allCases)
            ),
            payload: payload
        )
        #expect(selected != anonymous)
    }

    @Test @MainActor
    func populationTiersOnlyMatterWhileInvalidScoresAreVisible() throws {
        let anonymous = try visibleInputsSession()
        let player = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(
            accountId: "fixture-player", displayName: "Fixture Player"
        ))
        let selected = try visibleInputsSession(player: player)
        let firstCurve = SongPopulationTierTable(byChart: [
            Instrument.lead.rawValue: SongPopulationTiers(
                baseCount: 10, tiers: [.init(leeway: 1, total: 8)]
            )
        ])
        let secondCurve = SongPopulationTierTable(byChart: [
            Instrument.lead.rawValue: SongPopulationTiers(
                baseCount: 20, tiers: [.init(leeway: 1, total: 18)]
            )
        ])
        let first = visibleInputsPayload(
            visibleInputsSong(populationTiers: firstCurve)
        )
        let second = visibleInputsPayload(
            visibleInputsSong(populationTiers: secondCurve)
        )
        let ordinary = SongsSettings()
        let ordinaryFirst = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: anonymous, payload: first, settings: ordinary,
                instrument: nil, visibleInstruments: Set(Instrument.allCases)
            ),
            payload: first
        )
        let ordinarySecond = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: anonymous, payload: second, settings: ordinary,
                instrument: nil, visibleInstruments: Set(Instrument.allCases)
            ),
            payload: second
        )
        #expect(ordinaryFirst == ordinarySecond)

        var invalid = ordinary
        invalid.filterInvalidScores = true
        let filteredFirst = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: selected, payload: first, settings: invalid,
                instrument: nil, visibleInstruments: Set(Instrument.allCases)
            ),
            payload: first
        )
        let filteredSecond = SongsVisibleInputs.make(
            pipeline: SongsPipeline(
                session: selected, payload: second, settings: invalid,
                instrument: nil, visibleInstruments: Set(Instrument.allCases)
            ),
            payload: second
        )
        #expect(filteredFirst != filteredSecond)
    }

    @Test @MainActor
    func shopOffersMatterOnlyWhileShopIsVisibleAndIgnoreLastUpdated() async throws {
        func shopSession(isNew: Bool, lastUpdated: String) throws -> FestivalSession {
            let client = try FestivalAPI(
                baseURL: URL(string: "http://127.0.0.1:1")!,
                transport: VisibleShopTransport(
                    isNew: isNew, lastUpdated: lastUpdated
                )
            )
            return FestivalSession(factory: { client })
        }
        let unchangedA = try shopSession(isNew: false, lastUpdated: "one")
        let unchangedB = try shopSession(isNew: false, lastUpdated: "two")
        let changed = try shopSession(isNew: true, lastUpdated: "two")
        _ = try await unchangedA.shop()
        _ = try await unchangedB.shop()
        _ = try await changed.shop()
        let payload = visibleInputsPayload(visibleInputsSong())
        func inputs(_ session: FestivalSession, hidden: Bool) -> SongsVisibleInputs {
            var settings = SongsSettings()
            settings.hideShop = hidden
            return SongsVisibleInputs.make(
                pipeline: SongsPipeline(
                    session: session, payload: payload, settings: settings,
                    instrument: nil, visibleInstruments: Set(Instrument.allCases)
                ),
                payload: payload
            )
        }
        #expect(inputs(unchangedA, hidden: false) == inputs(unchangedB, hidden: false))
        #expect(inputs(unchangedA, hidden: false) != inputs(changed, hidden: false))
        #expect(inputs(unchangedA, hidden: true) == inputs(changed, hidden: true))
    }
}
