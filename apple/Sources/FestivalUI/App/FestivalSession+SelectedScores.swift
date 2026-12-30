import FestivalCore
import Foundation

/// The selected player's scores as saved on this device, read together with their publication.
struct SavedPlayerScores: Sendable {
    let scores: [PlayerScore]
    let publication: Int
}

// MARK: - Selected-profile scores readiness

extension FestivalSession {
    /// Whether a profile is selected and nothing is known about its scores yet.
    ///
    /// A page that shows the profile's scores keeps its first load waiting while this is true, so it never opens with a
    /// "Loading scores" line or a row that arrives late (`load-transition` R21). It always ends: ``loadSelectedScores()``
    /// turns a read that brings no answer into a failure.
    var isAwaitingSelectedScores: Bool {
        if selectedPlayer != nil { return playerLoadState == .loading }
        return selectedBand != nil && bandLoadState == .loading
    }

    /// Starts reading the saved scores beside the launch, so they are ready with the saved songs. Never uses the network.
    func startSavedScoresRead() {
        guard savedPlayerScoresRead == nil, let accountId = selectedPlayer?.accountId, playerLoadState == .loading,
              SyncDomainSettings.selectedProfileScores.value(in: syncSettingsStorage) else { return }
        savedPlayerScoresRead = (accountId, dataRouter.savedPlayerScores(accountId))
    }

    /// Waits until the selected profile's scores are known or known to be unavailable. Returns at once when they are.
    func awaitSelectedScores() async {
        if isAwaitingSelectedScores { await loadSelectedScores() }
    }

    /// Reads the selected profile's scores when they are missing or failed.
    ///
    /// Every page shares one read, which a page leaving the screen does not cancel. When a newer publication is being
    /// prepared the answer arrives with it; when that brings none either, the state becomes a failure the page can show.
    func loadSelectedScores() async {
        while needsSelectedScores {
            let subject = selectedScoresSubject
            if let running = selectedScoresRead {
                await running.task.value
                if running.subject == subject { return }
                continue
            }
            let task = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.readSelectedScoresOnce()
                self.selectedScoresRead = nil
            }
            selectedScoresRead = (subject, task)
            await task.value
            if selectedScoresSubject == subject { return }
        }
    }

    private var needsSelectedScores: Bool {
        let state = selectedPlayer != nil ? playerLoadState : bandLoadState
        guard selectedPlayer != nil || selectedBand != nil else { return false }
        switch state {
        case .loading, .failed: return true
        case .none, .syncing, .available: return false
        }
    }

    private var selectedScoresSubject: String? {
        if let selectedPlayer { return "p:\(selectedPlayer.accountId)" }
        return selectedBand.map { "b:\($0.bandType.rawValue):\($0.teamKey)" }
    }

    private func readSelectedScoresOnce() async {
        let subject = selectedScoresSubject
        for _ in 0..<2 {
            if selectedPlayer != nil { await refreshSelectedPlayer() } else { await refreshSelectedBand() }
            guard isAwaitingSelectedScores, selectedScoresSubject == subject else { break }
            await awaitPublicationStaging()
            guard isAwaitingSelectedScores, selectedScoresSubject == subject else { break }
        }
        if isAwaitingSelectedScores, selectedScoresSubject == subject {
            let issue = ServiceIssue.unavailable(retryAfter: nil)
            dispatchPublication(.selectedScoresUnanswered(issue: issue, message: issue.message))
            bumpSyncRevisions([selectedPlayer != nil ? .selectedPlayerScores : .selectedBandScores])
        }
        LaunchTimeline.mark("scores.ready")
    }

    // MARK: Saved scores beside saved songs

    /// The publication of the saved songs a cold launch shows before any live publication is known, or nil.
    ///
    /// Saved scores of the same publication belong with those songs even while a newer publication is being prepared.
    var savedSongsPublication: Int? {
        guard publicationId == nil, let committedCatalog, committedCatalog.isStale else { return nil }
        return committedCatalog.observedPublicationId
    }

    /// The selected player's saved scores when they belong with the saved songs on screen; never waits for the network.
    func savedScoresForSavedSongs(accountId: String) async -> SavedPlayerScores? {
        await songsSyncEngine.waitForDiskSeed()
        guard savedSongsPublication != nil, !selectedPlayerSyncingPaused, !isSelectedPlayerPendingSyncing(accountId: accountId),
              SyncDomainSettings.selectedProfileScores.value(in: syncSettingsStorage) else { return nil }
        let early = savedPlayerScoresRead
        savedPlayerScoresRead = nil
        let saved: [SavedPlayerScores]
        if let early, early.accountId == accountId {
            saved = await early.task.value
        } else {
            saved = await dataRouter.savedPlayerScores(accountId).value
        }
        return saved.first { $0.publication == savedSongsPublication }
    }

    /// Keeps the selected player's live scores for the next cold launch, once their publication is the one in use.
    func saveSelectedScores(_ payload: PlayerProfilePayload) {
        guard payload.state == .available, !payload.isLocal, let data = payload.rawData, let accountId = selectedPlayer?.accountId,
              payload.profile.accountId.caseInsensitiveCompare(accountId) == .orderedSame,
              payload.observedPublicationId == publicationId, selectedPlayerScoreObservation == publicationId,
              SyncDomainSettings.selectedProfileScores.value(in: syncSettingsStorage) else { return }
        let store = offlineStore
        let publication = payload.observedPublicationId
        Task.detached(priority: .utility) {
            await store.saveCachedPlayerScores(accountId: accountId, data: data, publicationId: publication)
        }
    }
}
