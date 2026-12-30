import Foundation
import FestivalCore

/// Where one Songs payload may enter the publication-stable session.
struct SongsCatalogSource {
    enum Disposition: Equatable {
        case ignoreFixture
        case initial
        case stage(Int)
        case quiet
        case behind
    }

    /// Classify a validated catalogue without projecting stale provenance.
    ///
    /// - Parameters:
    ///   - payload: Validated catalogue from disk, sync, or legacy HTTP.
    ///   - currentPublicationId: Current coherent live observation.
    ///   - pendingPublicationId: Publication currently staging.
    ///   - committed: Catalogue currently visible.
    ///   - fixtureScenario: Whether loopback fixture behavior owns catalogue reads.
    static func disposition(
        for payload: CatalogPayload,
        currentPublicationId: Int?,
        pendingPublicationId: Int?,
        committed: CatalogPayload?,
        fixtureScenario: Bool
    ) -> Disposition {
        if fixtureScenario { return .ignoreFixture }
        let observed = payload.observedPublicationId
        if let current = currentPublicationId, observed < current { return .behind }
        if committed?.isStale == true || pendingPublicationId != nil {
            return .stage(observed)
        }
        guard let current = currentPublicationId else { return .initial }
        if observed > current { return .stage(observed) }
        if observed == current, committed?.isStale == false {
            return .quiet
        }
        return .initial
    }

    /// A failed or loading Songs view may recover only from the current live publication.
    static func canApplyQuietUpdate(
        _ payload: CatalogPayload?, publicationId: Int?, pendingPublicationId: Int?
    ) -> Bool {
        guard let payload, !payload.isStale, pendingPublicationId == nil,
              let publicationId else { return false }
        return payload.observedPublicationId == publicationId
    }

    /// Allow an initial disk catalogue only before any publication rollover; a reload
    /// suspended for artwork must never replace rows with another publication's bytes.
    /// A publication that is only staging has not rolled over: the disk catalogue is still
    /// the committed one, so its rows show now and the commit updates them in place.
    static func canAdoptReloadedPayload(
        _ payload: CatalogPayload, publicationId: Int?, pendingPublicationId: Int?,
        revision: Int, startedRevision: Int
    ) -> Bool {
        if payload.isStale { return publicationId == nil && revision == startedRevision }
        guard pendingPublicationId == nil else { return false }
        return publicationId == nil || payload.observedPublicationId == publicationId
    }
}

