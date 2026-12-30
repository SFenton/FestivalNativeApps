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

@Test func songsQuietRecoveryAcceptsOnlyCurrentLivePublication() {
    let live = catalogPayload(publication: 8)
    #expect(SongsCatalogSource.canApplyQuietUpdate(live, publicationId: 8, pendingPublicationId: nil))
    #expect(!SongsCatalogSource.canApplyQuietUpdate(live, publicationId: 9, pendingPublicationId: nil))
    #expect(!SongsCatalogSource.canApplyQuietUpdate(live, publicationId: 8, pendingPublicationId: 9))
    #expect(!SongsCatalogSource.canApplyQuietUpdate(live, publicationId: nil, pendingPublicationId: nil))
    #expect(!SongsCatalogSource.canApplyQuietUpdate(catalogPayload(publication: 8, stale: true),
        publicationId: 8, pendingPublicationId: nil))
    #expect(!SongsCatalogSource.canApplyQuietUpdate(nil, publicationId: 8, pendingPublicationId: nil))
}

@Test func songsQuietRecoveryRejectsPublicationRolloverObservedDuringWait() {
    let candidate = catalogPayload(publication: 8)
    #expect(SongsCatalogSource.canApplyQuietUpdate(candidate, publicationId: 8, pendingPublicationId: nil))
    #expect(!SongsCatalogSource.canApplyQuietUpdate(candidate, publicationId: 9, pendingPublicationId: nil))
    #expect(!SongsCatalogSource.canApplyQuietUpdate(candidate, publicationId: 8, pendingPublicationId: 9))
    #expect(!SongsCatalogSource.canApplyQuietUpdate(catalogPayload(publication: 8, stale: true),
        publicationId: 8, pendingPublicationId: nil))
}

@Test func songsReloadRejectsPublicationRolloverWhilePrimingArtwork() {
    let live = catalogPayload(publication: 8)
    let disk = catalogPayload(publication: 8, stale: true)
    #expect(SongsCatalogSource.canAdoptReloadedPayload(live, publicationId: 8, pendingPublicationId: nil, revision: 2, startedRevision: 1))
    #expect(!SongsCatalogSource.canAdoptReloadedPayload(live, publicationId: 9, pendingPublicationId: nil, revision: 2, startedRevision: 1))
    #expect(!SongsCatalogSource.canAdoptReloadedPayload(live, publicationId: 8, pendingPublicationId: 9, revision: 2, startedRevision: 1))
    #expect(SongsCatalogSource.canAdoptReloadedPayload(disk, publicationId: nil, pendingPublicationId: nil, revision: 1, startedRevision: 1))
    // Staging a newer publication is not a rollover yet: the saved rows stay the committed ones until it lands.
    #expect(SongsCatalogSource.canAdoptReloadedPayload(disk, publicationId: nil, pendingPublicationId: 9, revision: 1, startedRevision: 1))
    #expect(!SongsCatalogSource.canAdoptReloadedPayload(disk, publicationId: nil, pendingPublicationId: nil, revision: 2, startedRevision: 1))
    #expect(!SongsCatalogSource.canAdoptReloadedPayload(disk, publicationId: 8, pendingPublicationId: nil, revision: 1, startedRevision: 1))
}
