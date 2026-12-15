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
}

