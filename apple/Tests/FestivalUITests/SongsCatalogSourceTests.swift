import Testing
@testable import FestivalCore
@testable import FestivalUI

private func catalogPayload(
    publication: Int, stale: Bool = false
) -> CatalogPayload {
    CatalogPayload(
        catalog: SongsResponse(count: 0, currentSeason: nil, songs: []),
        publicationId: stale ? nil : publication,
        observedPublicationId: publication,
        isStale: stale
    )
}

@Test func songsCatalogSourceStagesDiskAndAdvancedPublications() {
    let stale = catalogPayload(publication: 8, stale: true)
    let live = catalogPayload(publication: 8)
    #expect(SongsCatalogSource.disposition(
        for: live,
        currentPublicationId: 8,
        pendingPublicationId: nil,
        committed: stale,
        fixtureScenario: false
    ) == .stage(8))
    #expect(SongsCatalogSource.disposition(
        for: catalogPayload(publication: 9),
        currentPublicationId: 8,
        pendingPublicationId: nil,
        committed: live,
        fixtureScenario: false
    ) == .stage(9))
}

@Test func songsCatalogSourceUsesQuietRevisionOnlyForCoherentDelta() {
    let current = catalogPayload(publication: 8)
    #expect(SongsCatalogSource.disposition(
        for: current,
        currentPublicationId: 8,
        pendingPublicationId: nil,
        committed: current,
        fixtureScenario: false
    ) == .quiet)
    #expect(SongsCatalogSource.disposition(
        for: catalogPayload(publication: 7),
        currentPublicationId: 8,
        pendingPublicationId: nil,
        committed: current,
        fixtureScenario: false
    ) == .behind)
    #expect(SongsCatalogSource.disposition(
        for: current,
        currentPublicationId: nil,
        pendingPublicationId: nil,
        committed: nil,
        fixtureScenario: true
    ) == .ignoreFixture)
}

