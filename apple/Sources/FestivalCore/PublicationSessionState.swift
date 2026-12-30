import Foundation

// MARK: - Publication session types

/// No selected result can silently fall back to an anonymous score card.
public enum SelectedPlayerLoadState: Equatable, Sendable {
    case none, loading, available, syncing, failed(ServiceIssue)
}

/// Generation stamp for a player-profile read so deferred UI can revalidate adoption.
public struct SelectedProfileReadStamp: Equatable, Sendable {
    public let accountId: String
    public let readSeq: Int
    public let selectionRevision: Int
    public let wasSelectedAtStart: Bool
    public let isLocal: Bool

    public init(accountId: String, readSeq: Int, selectionRevision: Int, wasSelectedAtStart: Bool, isLocal: Bool) {
        self.accountId = accountId
        self.readSeq = readSeq
        self.selectionRevision = selectionRevision
        self.wasSelectedAtStart = wasSelectedAtStart
        self.isLocal = isLocal
    }
}

/// Whether Songs Sync or another read supplied the publication stage.
public enum PublicationCommitSource: Equatable, Sendable { case engine, direct }

/// Newest live selected-player response observed for an unresolved target publication.
public struct PendingSelectedPlayerRead: Equatable, Sendable {
    public let targetPublicationId: Int
    public let accountId: String
    public let selectionRevision: Int
    public let readSeq: Int
    public let payload: PlayerProfilePayload

    public init(targetPublicationId: Int, accountId: String, selectionRevision: Int, readSeq: Int, payload: PlayerProfilePayload) {
        self.targetPublicationId = targetPublicationId
        self.accountId = accountId
        self.selectionRevision = selectionRevision
        self.readSeq = readSeq
        self.payload = payload
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.targetPublicationId == rhs.targetPublicationId
            && lhs.accountId.caseInsensitiveCompare(rhs.accountId) == .orderedSame
            && lhs.selectionRevision == rhs.selectionRevision && lhs.readSeq == rhs.readSeq
            && lhs.payload.state == rhs.payload.state && lhs.payload.publicationId == rhs.payload.publicationId
            && lhs.payload.observedPublicationId == rhs.payload.observedPublicationId
    }
}

/// Pure publication, selection and read-generation state for one native session.
public struct PublicationSessionState: Equatable, Sendable {
    // MARK: - Publication Lifecycle
    public var publicationId: Int? = nil
    public var pendingPublicationId: Int? = nil
    public var pausedPublicationId: Int? = nil
    /// Session-scoped response-header proof; never cleared on deselection.
    public var pinnedPublicationId: Int? = nil
    /// Mirrors a stale cold-launch catalogue without observing its generation.
    public var hasStaleDiskCatalog: Bool = false

    public var unresolvedPublicationId: Int? {
        switch (pendingPublicationId, pausedPublicationId) {
        case let (a?, b?): max(a, b)
        case let (a?, nil): a
        case let (nil, b?): b
        case (nil, nil): nil
        }
    }

    // MARK: - Selection & Mutual Exclusion
    public var selectedPlayer: SelectedPlayerIdentity? = nil
    public var selectedBand: SelectedBandIdentity? = nil
    public var selectionRevision: Int = 0

    // MARK: - Selected Player Metadata
    public var selectedPlayerScoreObservation: Int? = nil
    public var selectedPlayerScoreSourceIsLocal = false
    public var playerLoadState: SelectedPlayerLoadState = .none
    public var selectedPlayerSyncingPaused = false
    public var playerError: String? = nil

    // MARK: - Selected Band Metadata
    public var selectedBandScoreObservation: Int? = nil
    public var selectedBandScoreSourceIsLocal = false
    public var bandLoadState: SelectedPlayerLoadState = .none

    // MARK: - Internal Monotonic Counters & Staging Read
    public var profileRequestRevision = 0
    public var bandRequestRevision = 0
    public var nextSelectedProfileReadSeq = 0
    public var committedSelectedProfileReadSeq = 0
    public var latestPendingSelectedPlayerRead: PendingSelectedPlayerRead? = nil
    /// Bumped whenever a pending read changes or is cleared.
    public var pendingSelectedPlayerReadRevision = 0

    public init() {}

    /// Verify the structural rules in debug builds and deterministic tests.
    public func assertInvariants() {
        if let pending = pendingPublicationId { assert(publicationId.map { pending > $0 } ?? hasStaleDiskCatalog) }
        if let paused = pausedPublicationId { assert(publicationId.map { paused > $0 } ?? hasStaleDiskCatalog) }
        if selectedPlayer == nil {
            assert(playerLoadState == .none && !selectedPlayerSyncingPaused && selectedPlayerScoreObservation == nil
                && !selectedPlayerScoreSourceIsLocal && latestPendingSelectedPlayerRead == nil)
        }
        if selectedBand == nil {
            assert(bandLoadState == .none && selectedBandScoreObservation == nil && !selectedBandScoreSourceIsLocal)
        }
        assert(!(selectedPlayer != nil && selectedBand != nil))
        assert(committedSelectedProfileReadSeq <= nextSelectedProfileReadSeq)
        if let pending = latestPendingSelectedPlayerRead {
            assert(selectedPlayer != nil && pending.selectionRevision == selectionRevision
                && pending.accountId.caseInsensitiveCompare(selectedPlayer!.accountId) == .orderedSame
                && (unresolvedPublicationId.map { pending.targetPublicationId <= $0 } ?? false))
        }
        if selectedPlayerSyncingPaused {
            assert(selectedPlayer != nil && selectedPlayerScoreObservation == nil && !selectedPlayerScoreSourceIsLocal)
        }
        if playerLoadState == .syncing {
            assert(selectedPlayer != nil && selectedPlayerScoreObservation == nil && !selectedPlayerScoreSourceIsLocal)
        }
    }

    /// Capture the current committed selected-player read generation.
    public func currentSelectedProfileReadStamp(accountId: String, isLocal: Bool) -> SelectedProfileReadStamp {
        .init(accountId: accountId, readSeq: committedSelectedProfileReadSeq, selectionRevision: selectionRevision,
              wasSelectedAtStart: selectedPlayer?.accountId.caseInsensitiveCompare(accountId) == .orderedSame, isLocal: isLocal)
    }

    /// Whether a newer read, selection change or local syncing pause supersedes a stamp.
    public func isSelectedPlayerReadSuperseded(_ stamp: SelectedProfileReadStamp) -> Bool {
        func supersededByPending() -> Bool {
            guard let pending = latestPendingSelectedPlayerRead, pending.targetPublicationId == unresolvedPublicationId,
                  pending.selectionRevision == stamp.selectionRevision,
                  pending.accountId.caseInsensitiveCompare(stamp.accountId) == .orderedSame else { return false }
            return stamp.readSeq < pending.readSeq
        }
        if stamp.wasSelectedAtStart {
            if stamp.selectionRevision != selectionRevision { return true }
            if stamp.isLocal && selectedPlayerSyncingPaused { return true }
            if stamp.readSeq < committedSelectedProfileReadSeq { return true }
            return supersededByPending()
        }
        guard let identity = selectedPlayer, identity.accountId.caseInsensitiveCompare(stamp.accountId) == .orderedSame else { return false }
        if stamp.selectionRevision != selectionRevision { return true }
        if stamp.isLocal && selectedPlayerSyncingPaused { return true }
        if stamp.readSeq < committedSelectedProfileReadSeq { return true }
        return supersededByPending()
    }

    /// Whether the selected account's newest unresolved live read is HTTP 202.
    public func isSelectedPlayerPendingSyncing(accountId: String) -> Bool {
        guard let pending = latestPendingSelectedPlayerRead, pending.targetPublicationId == unresolvedPublicationId,
              pending.selectionRevision == selectionRevision,
              pending.accountId.caseInsensitiveCompare(accountId) == .orderedSame else { return false }
        return pending.payload.state == .syncing
    }

    /// Whether only a newer, uncommitted available read supersedes a local stamp.
    public func isLocalReadSupersededOnlyByPendingAvailable(_ stamp: SelectedProfileReadStamp) -> Bool {
        guard stamp.isLocal else { return false }
        if stamp.wasSelectedAtStart {
            if stamp.selectionRevision != selectionRevision || selectedPlayerSyncingPaused
                || stamp.readSeq < committedSelectedProfileReadSeq { return false }
        } else {
            guard let identity = selectedPlayer, identity.accountId.caseInsensitiveCompare(stamp.accountId) == .orderedSame,
                  stamp.selectionRevision == selectionRevision, !selectedPlayerSyncingPaused,
                  stamp.readSeq >= committedSelectedProfileReadSeq else { return false }
        }
        guard let pending = latestPendingSelectedPlayerRead, pending.targetPublicationId == unresolvedPublicationId,
              pending.selectionRevision == stamp.selectionRevision,
              pending.accountId.caseInsensitiveCompare(stamp.accountId) == .orderedSame,
              stamp.readSeq < pending.readSeq else { return false }
        return pending.payload.state == .available
    }

    /// The newer same-selection read observed for a publication stage, if any.
    public func newerPendingSelectedPlayerRead(target: Int, accountId: String, selectionRevision: Int, afterReadSeq: Int) -> PendingSelectedPlayerRead? {
        guard let pending = latestPendingSelectedPlayerRead, pending.targetPublicationId == target,
              pending.selectionRevision == selectionRevision, pending.accountId.caseInsensitiveCompare(accountId) == .orderedSame,
              pending.readSeq > afterReadSeq else { return nil }
        return pending
    }

    /// Whether selected player scores can be applied to this catalogue observation.
    public func hasCurrentPlayerScores(forCatalogue catalogueObservation: Int?, committedCatalogue: Int?) -> Bool {
        guard selectedPlayer != nil, playerLoadState == .available, !selectedPlayerSyncingPaused, let catalogueObservation else { return false }
        return SongRelatedPublicationPolicy.matchesRetained(catalogue: catalogueObservation, related: selectedPlayerScoreObservation,
            current: publicationId, committedCatalogue: committedCatalogue, sourceIsLocal: selectedPlayerScoreSourceIsLocal)
    }

    /// Whether selected band scores can be applied to this catalogue observation.
    public func hasCurrentBandScores(forCatalogue catalogueObservation: Int?, committedCatalogue: Int?) -> Bool {
        guard selectedBand != nil, bandLoadState == .available, let catalogueObservation else { return false }
        return SongRelatedPublicationPolicy.matchesRetained(catalogue: catalogueObservation, related: selectedBandScoreObservation,
            current: publicationId, committedCatalogue: committedCatalogue, sourceIsLocal: selectedBandScoreSourceIsLocal)
    }

    /// Whether an atomically read ranking publication is stale against the live target or cold catalogue.
    public func isLocalRankingPublicationStale(_ publication: Int, activeCatalog: Int?) -> Bool {
        let target = max(publicationId ?? 0, unresolvedPublicationId ?? 0)
        if target != 0 { return publication != target }
        return !SongRelatedPublicationPolicy.matchesLocalCommitted(catalogue: activeCatalog, related: publication)
    }

    mutating func clearPendingRead() {
        if latestPendingSelectedPlayerRead != nil {
            latestPendingSelectedPlayerRead = nil
            pendingSelectedPlayerReadRevision += 1
        }
    }

    mutating func recordPending(_ accountId: String, _ payload: PlayerProfilePayload, _ startedIdentity: SelectedPlayerIdentity?,
                                _ startedSelectionRevision: Int, _ startedReadSeq: Int) -> Bool {
        guard let target = unresolvedPublicationId, payload.observedPublicationId == target, let identity = selectedPlayer,
              identity == startedIdentity, selectionRevision == startedSelectionRevision,
              identity.accountId.caseInsensitiveCompare(accountId) == .orderedSame else { return false }
        if let existing = latestPendingSelectedPlayerRead, existing.targetPublicationId == target,
           existing.selectionRevision == startedSelectionRevision, existing.accountId.caseInsensitiveCompare(accountId) == .orderedSame,
           startedReadSeq <= existing.readSeq { return true }
        latestPendingSelectedPlayerRead = .init(targetPublicationId: target, accountId: identity.accountId,
            selectionRevision: startedSelectionRevision, readSeq: startedReadSeq, payload: payload)
        pendingSelectedPlayerReadRevision += 1
        return false
    }
}

// MARK: - Reducer

/// Deterministic changes to a publication session.
public enum PublicationSessionAction: Sendable {
    case setStaleDiskCatalog(Bool)
    case acceptInitialCatalogPublication(Int)
    case observePublication(Int, retryPaused: Bool)
    case beginPublicationStaging(target: Int)
    case markPublicationStagingPaused(target: Int)
    case commitPublication(target: Int, expectedSelectionRevision: Int, playerIdentity: SelectedPlayerIdentity?, playerState: PlayerProfileState?,
                           playerHasValidScores: Bool, playerReadSeq: Int?, bandIdentity: SelectedBandIdentity?, bandHasValidScores: Bool)
    case recordPinnedPublication(Int)
    case restoreSelectedPlayer(SelectedPlayerIdentity)
    case recordInvalidStoredPlayer(String)
    case selectPlayer(identity: SelectedPlayerIdentity, observedPublicationId: Int, provenPublicationId: Int?)
    case deselectPlayer
    case beginPlayerRefresh(hasCoherentRetained: Bool)
    case beginProfileRead(accountId: String)
    case recordPendingSelectedPlayerRead(accountId: String, payload: PlayerProfilePayload, startedIdentity: SelectedPlayerIdentity?,
                                         startedSelectionRevision: Int, startedReadSeq: Int)
    case applyPlayerRefreshResult(identity: SelectedPlayerIdentity, requestRevision: Int, requestReadSeq: Int, startedSelectionRevision: Int,
                                  startedPublicationId: Int?, payload: PlayerProfilePayload, isLocal: Bool, hasValidScores: Bool,
                                  hasCoherentRetained: Bool, retainedObservation: Int?, retainedSourceIsLocal: Bool,
                                  retainedLoadState: SelectedPlayerLoadState, retainedError: String?, savedCatalogue: Int? = nil)
    case applyPlayerRefreshFailure(identity: SelectedPlayerIdentity, requestRevision: Int, requestReadSeq: Int, startedPublicationId: Int?,
                                   issue: ServiceIssue, errorDescription: String, hasCoherentRetained: Bool, retainedObservation: Int?,
                                   retainedSourceIsLocal: Bool, retainedLoadState: SelectedPlayerLoadState, retainedError: String?)
    case propagateSelectedPlayerProfileRead(accountId: String, payload: PlayerProfilePayload, startedIdentity: SelectedPlayerIdentity?,
                                            startedSelectionRevision: Int, startedReadSeq: Int, hasValidScores: Bool)
    case selectDebugBand(SelectedBandIdentity)
    case clearSelectedBand
    case beginBandRefresh(hasCoherentRetained: Bool)
    case applyBandRefreshResult(band: SelectedBandIdentity, requestRevision: Int, startedPublicationId: Int?, observedPublicationId: Int,
                                isLocal: Bool, hasValidScores: Bool, hasCoherentRetained: Bool, retainedObservation: Int?,
                                retainedSourceIsLocal: Bool, retainedLoadState: SelectedPlayerLoadState, savedCatalogue: Int? = nil)
    /// Ends a selected profile's `.loading` that no read and no publication answered.
    case selectedScoresUnanswered(issue: ServiceIssue, message: String)
    case applyBandRefreshFailure(band: SelectedBandIdentity, requestRevision: Int, startedPublicationId: Int?, issue: ServiceIssue,
                                 hasCoherentRetained: Bool, retainedObservation: Int?, retainedSourceIsLocal: Bool,
                                 retainedLoadState: SelectedPlayerLoadState)
    case setPublicationForTesting(publicationId: Int?, pendingPublicationId: Int?, pausedPublicationId: Int?)
}

/// Caller side effects authorized by one publication-session transition.
public enum PublicationSessionOutcome: Equatable, Sendable {
    case none
    case stagePublication(target: Int)
    case profileReadStarted(readSeq: Int, selectionRevision: Int, committedSeq: Int, wasSelected: Bool)
    case playerRefreshStarted(requestRevision: Int, readSeq: Int, selectionRevision: Int, publicationId: Int?)
    case bandRefreshStarted(requestRevision: Int)
    case playerRefreshDecision(committed: Bool, clearScores: Bool, restoreRetained: Bool, bumpPlayerScores: Bool)
    case profilePropagation(applied: Bool, clearScores: Bool, superseded: Bool, bumpPlayerScores: Bool)
    case pendingReadRecorded(supersededByNewerPending: Bool)
    case publicationCommitted(accepted: Bool, clearPlayerScores: Bool)
    case bandRefreshDecision(committed: Bool, clearScores: Bool, restoreRetained: Bool, bumpBandScores: Bool)
}

/// Pure, invariant-checked state transitions; side effects remain with the caller.
public enum PublicationSessionReducer {
    /// Apply one action and assert structural invariants in debug builds.
    public static func reduce(_ state: inout PublicationSessionState, _ action: PublicationSessionAction) -> PublicationSessionOutcome {
        let outcome = transition(&state, action)
        #if DEBUG
        state.assertInvariants()
        #endif
        return outcome
    }

    private static func transition(_ s: inout PublicationSessionState, _ action: PublicationSessionAction) -> PublicationSessionOutcome {
        switch action {
        case let .setStaleDiskCatalog(flag): s.hasStaleDiskCatalog = flag
        case let .acceptInitialCatalogPublication(id): s.publicationId = id
        case let .observePublication(id, retry):
            if let previous = s.publicationId {
                if id <= previous { return .none }
                if !retry, s.pendingPublicationId == nil, let paused = s.pausedPublicationId, id <= paused { return .none }
                let target = max(id, s.unresolvedPublicationId ?? id)
                s.pendingPublicationId = max(target, s.pendingPublicationId ?? target)
                return .stagePublication(target: s.pendingPublicationId!)
            }
            if s.hasStaleDiskCatalog {
                if let unresolved = s.unresolvedPublicationId, id <= unresolved {
                    if retry, s.pendingPublicationId == nil, s.pausedPublicationId != nil {
                        s.pendingPublicationId = unresolved
                        return .stagePublication(target: unresolved)
                    }
                    return .none
                }
                s.pendingPublicationId = max(id, s.unresolvedPublicationId ?? id)
                return .stagePublication(target: s.pendingPublicationId!)
            }
            s.publicationId = id
        case let .beginPublicationStaging(target):
            let effective = max(target, s.unresolvedPublicationId ?? target)
            guard s.publicationId.map({ effective > $0 }) ?? s.hasStaleDiskCatalog else { return .none }
            if let pending = s.latestPendingSelectedPlayerRead, pending.targetPublicationId < effective { s.clearPendingRead() }
            s.pendingPublicationId = max(effective, s.pendingPublicationId ?? effective)
            return .stagePublication(target: s.pendingPublicationId!)
        case let .markPublicationStagingPaused(target):
            guard s.pendingPublicationId == target else { return .none }
            s.pendingPublicationId = nil
            if s.publicationId.map({ target > $0 }) ?? s.hasStaleDiskCatalog {
                s.pausedPublicationId = max(s.pausedPublicationId ?? target, target)
            }
        case let .commitPublication(target, revision, player, playerState, validPlayer, readSeq, band, validBand):
            guard s.selectionRevision == revision, s.selectedPlayer == player, s.selectedBand == band else {
                return .publicationCommitted(accepted: false, clearPlayerScores: false)
            }
            s.publicationId = target; s.pendingPublicationId = nil; s.hasStaleDiskCatalog = false
            if let paused = s.pausedPublicationId, target >= paused { s.pausedPublicationId = nil }
            s.clearPendingRead()
            var clear = false
            if s.selectedPlayer != nil, let playerState {
                if let readSeq { s.committedSelectedProfileReadSeq = max(s.committedSelectedProfileReadSeq, readSeq) }
                else { s.nextSelectedProfileReadSeq += 1; s.committedSelectedProfileReadSeq = s.nextSelectedProfileReadSeq }
                s.playerError = nil
                if playerState == .syncing {
                    s.selectedPlayerScoreObservation = nil; s.selectedPlayerScoreSourceIsLocal = false
                    s.playerLoadState = .syncing; s.selectedPlayerSyncingPaused = true; clear = true
                } else if validPlayer {
                    s.selectedPlayerScoreObservation = target; s.selectedPlayerScoreSourceIsLocal = false
                    s.playerLoadState = .available; s.selectedPlayerSyncingPaused = false
                }
            }
            if s.selectedBand != nil && validBand {
                s.selectedBandScoreObservation = target; s.selectedBandScoreSourceIsLocal = false
                s.bandLoadState = .available; s.bandRequestRevision += 1
            }
            return .publicationCommitted(accepted: true, clearPlayerScores: clear)
        case let .recordPinnedPublication(id): s.pinnedPublicationId = id
        case let .restoreSelectedPlayer(identity): s.selectedPlayer = identity; s.playerLoadState = .loading
        case let .recordInvalidStoredPlayer(message): s.playerError = message
        case let .selectPlayer(identity, observed, proven):
            if let proven { s.pinnedPublicationId = proven }
            if s.selectedBand != nil {
                s.selectedBand = nil; s.selectedBandScoreObservation = nil; s.selectedBandScoreSourceIsLocal = false
                s.bandLoadState = .none; s.bandRequestRevision += 1
            }
            s.profileRequestRevision += 1; s.nextSelectedProfileReadSeq += 1; s.committedSelectedProfileReadSeq = s.nextSelectedProfileReadSeq
            s.clearPendingRead(); s.selectedPlayer = identity; s.selectedPlayerScoreObservation = observed
            s.selectedPlayerScoreSourceIsLocal = false; s.playerLoadState = .available; s.selectedPlayerSyncingPaused = false
            s.playerError = nil; s.selectionRevision += 1
        case .deselectPlayer:
            s.profileRequestRevision += 1; s.nextSelectedProfileReadSeq += 1; s.committedSelectedProfileReadSeq = s.nextSelectedProfileReadSeq
            s.clearPendingRead(); s.selectedPlayer = nil; s.selectedPlayerScoreObservation = nil; s.selectedPlayerScoreSourceIsLocal = false
            s.playerLoadState = .none; s.selectedPlayerSyncingPaused = false; s.playerError = nil; s.selectionRevision += 1
        case let .beginPlayerRefresh(coherent):
            s.profileRequestRevision += 1; s.nextSelectedProfileReadSeq += 1
            if !coherent { s.playerLoadState = .loading; s.selectedPlayerScoreObservation = nil; s.selectedPlayerScoreSourceIsLocal = false; s.playerError = nil }
            return .playerRefreshStarted(requestRevision: s.profileRequestRevision, readSeq: s.nextSelectedProfileReadSeq,
                                         selectionRevision: s.selectionRevision, publicationId: s.publicationId)
        case let .beginProfileRead(account):
            let selected = s.selectedPlayer?.accountId.caseInsensitiveCompare(account) == .orderedSame
            let committed = s.committedSelectedProfileReadSeq
            if selected { s.nextSelectedProfileReadSeq += 1 }
            return .profileReadStarted(readSeq: s.nextSelectedProfileReadSeq, selectionRevision: s.selectionRevision, committedSeq: committed, wasSelected: selected)
        case let .recordPendingSelectedPlayerRead(account, payload, identity, revision, seq):
            return .pendingReadRecorded(supersededByNewerPending: s.recordPending(account, payload, identity, revision, seq))
        case let .applyPlayerRefreshResult(identity, request, seq, revision, started, payload, local, valid, coherent, observation, source, load, error, saved):
            guard s.profileRequestRevision == request, seq > s.committedSelectedProfileReadSeq, s.selectedPlayer == identity else {
                return .playerRefreshDecision(committed: false, clearScores: false, restoreRetained: false, bumpPlayerScores: false)
            }
            let previous = s.playerLoadState
            if local && s.selectedPlayerSyncingPaused {
                s.committedSelectedProfileReadSeq = seq; s.selectedPlayerScoreObservation = nil; s.selectedPlayerScoreSourceIsLocal = false
                s.playerError = nil; s.playerLoadState = .syncing
                return .playerRefreshDecision(committed: true, clearScores: true, restoreRetained: false, bumpPlayerScores: previous != .syncing)
            }
            guard SongRelatedPublicationPolicy.acceptsSelected(publication: payload.publicationId, observed: payload.observedPublicationId,
                current: s.publicationId, pending: s.unresolvedPublicationId, sourceIsLocal: local, savedCatalogue: saved) else {
                if !local { _ = s.recordPending(identity.accountId, payload, identity, revision, seq) }
                if s.unresolvedPublicationId == nil { s.committedSelectedProfileReadSeq = seq }
                let restore = coherent && s.publicationId == started
                if restore { s.selectedPlayerScoreObservation = observation; s.selectedPlayerScoreSourceIsLocal = source; s.playerLoadState = load; s.playerError = error }
                return .playerRefreshDecision(committed: true, clearScores: false, restoreRetained: restore, bumpPlayerScores: previous != s.playerLoadState)
            }
            s.committedSelectedProfileReadSeq = seq
            if payload.state == .syncing {
                s.selectedPlayerScoreObservation = nil; s.selectedPlayerScoreSourceIsLocal = false; s.playerError = nil
                s.playerLoadState = .syncing; s.selectedPlayerSyncingPaused = true
                return .playerRefreshDecision(committed: true, clearScores: true, restoreRetained: false, bumpPlayerScores: previous != .syncing)
            }
            guard valid else { return .playerRefreshDecision(committed: false, clearScores: false, restoreRetained: false, bumpPlayerScores: false) }
            s.selectedPlayerScoreObservation = payload.observedPublicationId; s.selectedPlayerScoreSourceIsLocal = local
            s.playerError = nil; s.playerLoadState = .available; s.selectedPlayerSyncingPaused = false
            return .playerRefreshDecision(committed: true, clearScores: false, restoreRetained: false, bumpPlayerScores: previous != .available)
        case let .applyPlayerRefreshFailure(identity, request, seq, started, issue, message, coherent, observation, source, load, error):
            guard s.profileRequestRevision == request, seq > s.committedSelectedProfileReadSeq, s.selectedPlayer == identity,
                  s.publicationId == started else { return .playerRefreshDecision(committed: false, clearScores: false, restoreRetained: false, bumpPlayerScores: false) }
            s.committedSelectedProfileReadSeq = seq
            if coherent {
                s.selectedPlayerScoreObservation = observation; s.selectedPlayerScoreSourceIsLocal = source; s.playerLoadState = load; s.playerError = error
            } else {
                s.selectedPlayerScoreObservation = nil; s.selectedPlayerScoreSourceIsLocal = false; s.playerLoadState = .failed(issue); s.playerError = message
            }
            // `load` is the state before the read, not the `.loading` it set. Pages reload when these scores change, so
            // calling a repeated failure a change made them read the same failing profile without end.
            return .playerRefreshDecision(committed: true, clearScores: !coherent, restoreRetained: coherent, bumpPlayerScores: load != s.playerLoadState)
        case let .propagateSelectedPlayerProfileRead(account, payload, identity, revision, seq, valid):
            guard let selected = s.selectedPlayer, selected == identity, s.selectionRevision == revision,
                  selected.accountId.caseInsensitiveCompare(account) == .orderedSame else { return .profilePropagation(applied: false, clearScores: false, superseded: false, bumpPlayerScores: false) }
            guard seq > s.committedSelectedProfileReadSeq else { return .profilePropagation(applied: false, clearScores: false, superseded: true, bumpPlayerScores: false) }
            guard SongRelatedPublicationPolicy.acceptsSelected(publication: payload.publicationId, observed: payload.observedPublicationId,
                current: s.publicationId, pending: s.unresolvedPublicationId, sourceIsLocal: false) else {
                return .profilePropagation(applied: false, clearScores: false, superseded: s.recordPending(account, payload, identity, revision, seq), bumpPlayerScores: false)
            }
            let previous = s.playerLoadState
            if payload.state == .syncing {
                s.committedSelectedProfileReadSeq = seq; s.selectedPlayerScoreObservation = nil; s.selectedPlayerScoreSourceIsLocal = false
                s.playerError = nil; s.playerLoadState = .syncing; s.selectedPlayerSyncingPaused = true
                return .profilePropagation(applied: true, clearScores: true, superseded: false, bumpPlayerScores: previous != .syncing)
            }
            guard payload.state == .available, valid else { return .profilePropagation(applied: false, clearScores: false, superseded: false, bumpPlayerScores: false) }
            s.committedSelectedProfileReadSeq = seq; s.selectedPlayerScoreObservation = payload.observedPublicationId; s.selectedPlayerScoreSourceIsLocal = false
            s.playerError = nil; s.playerLoadState = .available; s.selectedPlayerSyncingPaused = false
            return .profilePropagation(applied: true, clearScores: false, superseded: false, bumpPlayerScores: previous != .available)
        case let .selectDebugBand(identity):
            s.selectedPlayer = nil; s.selectedPlayerScoreObservation = nil; s.selectedPlayerScoreSourceIsLocal = false
            s.playerLoadState = .none; s.selectedPlayerSyncingPaused = false; s.clearPendingRead()
            s.selectedBand = identity; s.bandLoadState = .loading
        case .clearSelectedBand:
            s.bandRequestRevision += 1; s.selectedBand = nil; s.selectedBandScoreObservation = nil
            s.selectedBandScoreSourceIsLocal = false; s.bandLoadState = .none
        case let .beginBandRefresh(coherent):
            s.bandRequestRevision += 1
            if !coherent { s.bandLoadState = .loading; s.selectedBandScoreObservation = nil; s.selectedBandScoreSourceIsLocal = false }
            return .bandRefreshStarted(requestRevision: s.bandRequestRevision)
        case let .applyBandRefreshResult(band, request, _, observed, local, valid, coherent, observation, source, load, saved):
            guard s.bandRequestRevision == request, s.selectedBand == band else { return .bandRefreshDecision(committed: false, clearScores: false, restoreRetained: false, bumpBandScores: false) }
            guard SongRelatedPublicationPolicy.acceptsSelected(publication: local ? observed : nil, observed: observed, current: s.publicationId,
                pending: s.unresolvedPublicationId, sourceIsLocal: local, savedCatalogue: saved) else {
                if coherent { s.selectedBandScoreObservation = observation; s.selectedBandScoreSourceIsLocal = source; s.bandLoadState = load }
                return .bandRefreshDecision(committed: true, clearScores: false, restoreRetained: coherent, bumpBandScores: false)
            }
            guard valid else { return .bandRefreshDecision(committed: false, clearScores: false, restoreRetained: false, bumpBandScores: false) }
            s.selectedBandScoreObservation = observed; s.selectedBandScoreSourceIsLocal = local; s.bandLoadState = .available
            return .bandRefreshDecision(committed: true, clearScores: false, restoreRetained: false, bumpBandScores: true)
        case let .applyBandRefreshFailure(band, request, _, issue, coherent, observation, source, load):
            guard s.bandRequestRevision == request, s.selectedBand == band else { return .bandRefreshDecision(committed: false, clearScores: false, restoreRetained: false, bumpBandScores: false) }
            if coherent { s.selectedBandScoreObservation = observation; s.selectedBandScoreSourceIsLocal = source; s.bandLoadState = load }
            else { s.selectedBandScoreObservation = nil; s.selectedBandScoreSourceIsLocal = false; s.bandLoadState = .failed(issue) }
            return .bandRefreshDecision(committed: true, clearScores: !coherent, restoreRetained: coherent, bumpBandScores: true)
        case let .selectedScoresUnanswered(issue, message):
            if s.selectedPlayer != nil, s.playerLoadState == .loading { s.playerLoadState = .failed(issue); s.playerError = message }
            else if s.selectedBand != nil, s.bandLoadState == .loading { s.bandLoadState = .failed(issue) }
        case let .setPublicationForTesting(id, pending, paused):
            s.publicationId = id; s.pendingPublicationId = pending; s.pausedPublicationId = paused
            if id == nil && (pending != nil || paused != nil) { s.hasStaleDiskCatalog = true }
            if let read = s.latestPendingSelectedPlayerRead, s.unresolvedPublicationId == nil || s.unresolvedPublicationId! < read.targetPublicationId { s.clearPendingRead() }
        }
        return .none
    }
}
