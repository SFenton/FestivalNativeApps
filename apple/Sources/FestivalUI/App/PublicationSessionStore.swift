import Foundation
import Observation
import FestivalCore

/// Equality-guarded observable projections of the pure publication session state.
@MainActor
@Observable
public final class PublicationSessionStore {
    @ObservationIgnored private var _state = PublicationSessionState()

    // MARK: - Observable Projections
    public private(set) var publicationId: Int? = nil
    public private(set) var pendingPublicationId: Int? = nil
    public private(set) var pausedPublicationId: Int? = nil
    public private(set) var selectedPlayer: SelectedPlayerIdentity? = nil
    public private(set) var selectedBand: SelectedBandIdentity? = nil
    public private(set) var selectionRevision = 0
    public private(set) var selectedPlayerScoreObservation: Int? = nil
    public private(set) var selectedPlayerScoreSourceIsLocal = false
    public private(set) var playerLoadState: SelectedPlayerLoadState = .none
    public private(set) var selectedPlayerSyncingPaused = false
    public private(set) var playerError: String? = nil
    public private(set) var selectedBandScoreObservation: Int? = nil
    public private(set) var selectedBandScoreSourceIsLocal = false
    public private(set) var bandLoadState: SelectedPlayerLoadState = .none
    public private(set) var pendingSelectedPlayerReadRevision = 0

    public var unresolvedPublicationId: Int? {
        switch (pendingPublicationId, pausedPublicationId) {
        case let (a?, b?): max(a, b)
        case let (a?, nil): a
        case let (nil, b?): b
        case (nil, nil): nil
        }
    }

    public init() {}

    /// The complete non-observable snapshot for pure queries and tests.
    public func snapshot() -> PublicationSessionState { _state }

    // MARK: - Reactive Queries
    /// Observe pending-202 changes in mounted Profile views.
    public func isSelectedPlayerPendingSyncing(accountId: String) -> Bool {
        _ = pendingSelectedPlayerReadRevision
        return _state.isSelectedPlayerPendingSyncing(accountId: accountId)
    }

    /// Observe pending available changes when a local retry must not advance past them.
    public func isLocalReadSupersededOnlyByPendingAvailable(_ stamp: SelectedProfileReadStamp) -> Bool {
        _ = pendingSelectedPlayerReadRevision
        return _state.isLocalReadSupersededOnlyByPendingAvailable(stamp)
    }

    /// Apply one reducer action, publishing only changed projections.
    @discardableResult
    public func dispatch(_ action: PublicationSessionAction) -> PublicationSessionOutcome {
        var next = _state
        let outcome = PublicationSessionReducer.reduce(&next, action)
        apply(next)
        return outcome
    }

    private func apply(_ next: PublicationSessionState) {
        _state = next
        if publicationId != next.publicationId { publicationId = next.publicationId }
        if pendingPublicationId != next.pendingPublicationId { pendingPublicationId = next.pendingPublicationId }
        if pausedPublicationId != next.pausedPublicationId { pausedPublicationId = next.pausedPublicationId }
        if selectedPlayer != next.selectedPlayer { selectedPlayer = next.selectedPlayer }
        if selectedBand != next.selectedBand { selectedBand = next.selectedBand }
        if selectionRevision != next.selectionRevision { selectionRevision = next.selectionRevision }
        if selectedPlayerScoreObservation != next.selectedPlayerScoreObservation { selectedPlayerScoreObservation = next.selectedPlayerScoreObservation }
        if selectedPlayerScoreSourceIsLocal != next.selectedPlayerScoreSourceIsLocal { selectedPlayerScoreSourceIsLocal = next.selectedPlayerScoreSourceIsLocal }
        if playerLoadState != next.playerLoadState { playerLoadState = next.playerLoadState }
        if selectedPlayerSyncingPaused != next.selectedPlayerSyncingPaused { selectedPlayerSyncingPaused = next.selectedPlayerSyncingPaused }
        if playerError != next.playerError { playerError = next.playerError }
        if selectedBandScoreObservation != next.selectedBandScoreObservation { selectedBandScoreObservation = next.selectedBandScoreObservation }
        if selectedBandScoreSourceIsLocal != next.selectedBandScoreSourceIsLocal { selectedBandScoreSourceIsLocal = next.selectedBandScoreSourceIsLocal }
        if bandLoadState != next.bandLoadState { bandLoadState = next.bandLoadState }
        if pendingSelectedPlayerReadRevision != next.pendingSelectedPlayerReadRevision { pendingSelectedPlayerReadRevision = next.pendingSelectedPlayerReadRevision }
    }
}
