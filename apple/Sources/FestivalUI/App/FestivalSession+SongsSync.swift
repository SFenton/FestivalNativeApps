import Foundation
import FestivalCore

extension FestivalSession {
    /// Publishes Songs' durable file size and row count without depending on artwork sync.
    func refreshSongsStorage(retainKnownWhenEmpty: Bool = false) async {
        let generation = syncStorage.nextGeneration()
        let snapshot = await songsStore.snapshot()
        let bytes = songsStore.rootDirectory.map {
            (try? FileManager.default.attributesOfItem(atPath: $0.appendingPathComponent("snapshot.json").path)[.size] as? NSNumber)?.int64Value ?? 0
        } ?? 0
        if retainKnownWhenEmpty, !SyncStorageModel.canClear(bytes: bytes, itemCount: snapshot.totalCount),
           let previous = syncStorage.domains[.songs],
           SyncStorageModel.canClear(bytes: previous.bytes, itemCount: previous.itemCount) {
            return
        }
        syncStorage.publish(.songs, bytes: bytes, itemCount: snapshot.totalCount, generation: generation)
    }
}

extension FestivalSession {
    /// Install a cold durable snapshot without observing its publication.
    func loadSongsFromDisk() async {
        guard committedCatalog == nil,
              let payload = try? await songsStore.loadFromDisk() else {
            return
        }
        installSavedSongs(payload)
    }

    /// Installs the durable snapshot now if its read has finished; never waits.
    ///
    /// - Returns: The installed catalogue, or nil when there is none yet or a catalogue is already in place.
    func installSavedSongsIfRead() -> CatalogPayload? {
        guard committedCatalog == nil, publicationId == nil, let payload = songsStore.catalogAlreadyRead else { return nil }
        installSavedSongs(payload)
        return payload
    }

    private func installSavedSongs(_ payload: CatalogPayload) {
        committedCatalog = payload
        dispatchPublication(.setStaleDiskCatalog(payload.isStale))
        applyCatalogPresentation(payload)
        LaunchTimeline.mark("songs.disk.installed")
        let candidates = payload.catalog.songs.compactMap(\.albumArt).filter {
            !$0.isEmpty
        }
        reconcileArtworkPaths(candidates)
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
        let previous = committedCatalog
        switch SongsCatalogSource.disposition(
            for: payload,
            currentPublicationId: publicationId,
            pendingPublicationId: unresolvedPublicationId,
            committed: committedCatalog,
            fixtureScenario: fixtureScenario
        ) {
        case .ignoreFixture:
            return false
        case .behind:
            return false
        case .initial:
            dispatchPublication(.acceptInitialCatalogPublication(payload.observedPublicationId))
            committedCatalog = payload
            if previous == nil || previous?.catalog != payload.catalog
                || previous?.isStale != payload.isStale {
                applyCatalogPresentation(payload)
                bumpSyncRevisions([.songs])
                let candidates = payload.catalog.songs.compactMap(\.albumArt).filter {
                    !$0.isEmpty
                }
                reconcileArtworkPaths(candidates)
            }
        case .quiet:
            committedCatalog = payload
            let changed = previous?.catalog != payload.catalog
                || previous?.isStale != payload.isStale
                || previous?.observedPublicationId != payload.observedPublicationId
            guard changed else {
                return publicationId == payload.observedPublicationId
            }
            applyCatalogPresentation(payload)
            bumpSyncRevisions([.songs])
            let candidates = payload.catalog.songs.compactMap(\.albumArt).filter {
                !$0.isEmpty
            }
            reconcileArtworkPaths(candidates)
        case let .stage(target):
            if previous?.isStale == true, !payload.isStale,
               publicationId == payload.observedPublicationId,
               unresolvedPublicationId == nil {
                committedCatalog = payload
                applyCatalogPresentation(payload)
                bumpSyncRevisions([.songs])
                let candidates = payload.catalog.songs.compactMap(\.albumArt).filter { !$0.isEmpty }
                reconcileArtworkPaths(candidates)
                return true
            }
            guard target >= (unresolvedPublicationId ?? target) else { return false }
            songsSyncEngine.deliverCatalogForStaging(payload)
            if publicationStageTask == nil {
                beginPublicationStaging(
                    target: target, catalog: payload, source: .engine
                )
            }
            if let publicationStageTask {
                await publicationStageTask.value
            }
            guard publicationId == target else { return false }
        }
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
