import Foundation
import FestivalCore

extension FestivalSession {
    /// Install a cold durable snapshot without observing its publication.
    func loadSongsFromDisk() async {
        guard committedCatalog == nil,
              let payload = try? await songsStore.loadFromDisk() else {
            return
        }
        committedCatalog = payload
        applyCatalogPresentation(payload)
        let candidates = payload.catalog.songs.compactMap(\.albumArt).filter {
            !$0.isEmpty
        }
        await reconcileArtworkPaths(candidates)
    }

    /// The coherent catalogue already held by the session, for quiet UI revisions.
    var committedCatalogPayload: CatalogPayload? { committedCatalog }

    /// Accept one validated live snapshot while preserving publication joins.
    ///
    /// - Returns: False when the snapshot is behind the coherent current observation.
    @discardableResult
    func acceptSyncedCatalog(_ payload: CatalogPayload) async -> Bool {
        let fixtureScenario =
            ProcessInfo.processInfo.environment["FST_FIXTURE_SCENARIO"] != nil
        switch SongsCatalogSource.disposition(
            for: payload,
            currentPublicationId: publicationId,
            pendingPublicationId: pendingPublicationId,
            committed: committedCatalog,
            fixtureScenario: fixtureScenario
        ) {
        case .ignoreFixture:
            return false
        case .behind:
            return false
        case .initial:
            publicationId = payload.observedPublicationId
            committedCatalog = payload
            applyCatalogPresentation(payload)
            catalogRevision += 1
        case .quiet:
            committedCatalog = payload
            applyCatalogPresentation(payload)
            catalogRevision += 1
        case let .stage(target):
            beginPublicationStaging(target: target, catalog: payload)
            if let publicationStageTask {
                await publicationStageTask.value
            }
            guard publicationId == target else { return false }
        }
        let candidates = payload.catalog.songs.compactMap(\.albumArt).filter {
            !$0.isEmpty
        }
        await reconcileArtworkPaths(candidates)
        return publicationId == payload.observedPublicationId
    }

    /// Start always-on songs syncing after a durable seed is installed.
    func startSongsSync() {
        songsSyncEngine.start()
    }

    func applyLegacySongsPayload(_ payload: CatalogPayload) async -> Bool {
        await acceptSyncedCatalog(payload)
    }
}
