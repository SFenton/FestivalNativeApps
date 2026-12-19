import Foundation
import XCTest
@testable import FestivalCore

final class PublicationSessionReducerTests: XCTestCase {
    private let player = try! SelectedPlayerIdentity(searchResult: .init(accountId: "fixture-player-1", displayName: "Fixture"))
    private let band = SelectedBandIdentity(bandType: .duets, teamKey: "fixture-player-1:fixture-player-2", displayName: "Band")

    private func apply(_ state: inout PublicationSessionState, _ action: PublicationSessionAction) -> PublicationSessionOutcome {
        let outcome = PublicationSessionReducer.reduce(&state, action)
        state.assertInvariants()
        return outcome
    }

    private func payload(_ state: PlayerProfileState = .available, _ id: Int = 8) -> PlayerProfilePayload {
        .init(profile: .init(accountId: player.accountId, displayName: player.displayName, scores: []),
              state: state, publicationId: id, observedPublicationId: id)
    }

    func testPublicationBoundsStaleDiskAndInvalidStoredIdentity() {
        var state = PublicationSessionState()
        _ = apply(&state, .recordInvalidStoredPlayer("invalid"))
        XCTAssertEqual(state.playerError, "invalid")
        XCTAssertNil(state.selectedPlayer)
        _ = apply(&state, .setStaleDiskCatalog(true))
        XCTAssertNil(state.publicationId)
        XCTAssertEqual(apply(&state, .observePublication(8, retryPaused: false)), .stagePublication(target: 8))
        XCTAssertEqual(apply(&state, .markPublicationStagingPaused(target: 8)), .none)
        XCTAssertEqual(state.pausedPublicationId, 8)
        XCTAssertEqual(apply(&state, .beginPublicationStaging(target: 8)), .stagePublication(target: 8))
        XCTAssertEqual(apply(&state, .commitPublication(target: 8, expectedSelectionRevision: 0, playerIdentity: nil, playerState: nil,
            playerHasValidScores: false, playerReadSeq: nil, bandIdentity: nil, bandHasValidScores: false)),
            .publicationCommitted(accepted: true, clearPlayerScores: false))
        XCTAssertEqual(apply(&state, .beginPublicationStaging(target: 8)), .none)
        XCTAssertNil(state.pausedPublicationId)
    }

    func testStrictSupersessionPendingAndLocalPausedDoNotClearPending() {
        var state = PublicationSessionState()
        _ = apply(&state, .acceptInitialCatalogPublication(7))
        _ = apply(&state, .selectPlayer(identity: player, observedPublicationId: 7, provenPublicationId: 7))
        let stamp = state.currentSelectedProfileReadStamp(accountId: player.accountId, isLocal: true)
        XCTAssertFalse(state.isSelectedPlayerReadSuperseded(stamp))
        _ = apply(&state, .observePublication(8, retryPaused: false))
        guard case let .profileReadStarted(seq, revision, _, _) = apply(&state, .beginProfileRead(accountId: player.accountId)) else { return XCTFail() }
        _ = apply(&state, .recordPendingSelectedPlayerRead(accountId: player.accountId, payload: payload(.syncing), startedIdentity: player,
            startedSelectionRevision: revision, startedReadSeq: seq))
        XCTAssertTrue(state.isSelectedPlayerReadSuperseded(stamp))
        XCTAssertTrue(state.isSelectedPlayerPendingSyncing(accountId: player.accountId))
        XCTAssertFalse(state.isLocalReadSupersededOnlyByPendingAvailable(stamp))
        _ = apply(&state, .markPublicationStagingPaused(target: 8))
        _ = apply(&state, .commitPublication(target: 8, expectedSelectionRevision: revision, playerIdentity: player, playerState: .syncing,
            playerHasValidScores: false, playerReadSeq: seq, bandIdentity: nil, bandHasValidScores: false))
        XCTAssertNil(state.latestPendingSelectedPlayerRead)
        _ = apply(&state, .observePublication(9, retryPaused: false))
        guard case let .playerRefreshStarted(request, read, selection, started) = apply(&state, .beginPlayerRefresh(hasCoherentRetained: false)) else { return XCTFail() }
        _ = apply(&state, .recordPendingSelectedPlayerRead(accountId: player.accountId, payload: payload(.syncing, 9), startedIdentity: player,
            startedSelectionRevision: selection, startedReadSeq: read))
        let result = apply(&state, .applyPlayerRefreshResult(identity: player, requestRevision: request, requestReadSeq: read,
            startedSelectionRevision: selection, startedPublicationId: started, payload: payload(.available, 8), isLocal: true,
            hasValidScores: true, hasCoherentRetained: false, retainedObservation: nil, retainedSourceIsLocal: false,
            retainedLoadState: .none, retainedError: nil))
        XCTAssertEqual(result, .playerRefreshDecision(committed: true, clearScores: true, restoreRetained: false, bumpPlayerScores: true))
        XCTAssertNotNil(state.latestPendingSelectedPlayerRead)
        XCTAssertEqual(state.playerLoadState, .syncing)
        XCTAssertTrue(state.isSelectedPlayerReadSuperseded(state.currentSelectedProfileReadStamp(accountId: player.accountId, isLocal: true)))
    }

    func testPendingAvailablePrunesAndDeselectPreservesPin() {
        var state = PublicationSessionState()
        _ = apply(&state, .selectDebugBand(band))
        _ = apply(&state, .acceptInitialCatalogPublication(7))
        _ = apply(&state, .selectPlayer(identity: player, observedPublicationId: 7, provenPublicationId: 7))
        XCTAssertNil(state.selectedBand)
        XCTAssertEqual(state.bandRequestRevision, 1)
        _ = apply(&state, .observePublication(8, retryPaused: false))
        let stamp = state.currentSelectedProfileReadStamp(accountId: player.accountId, isLocal: true)
        guard case let .profileReadStarted(seq, revision, _, _) = apply(&state, .beginProfileRead(accountId: player.accountId)) else { return XCTFail() }
        _ = apply(&state, .recordPendingSelectedPlayerRead(accountId: player.accountId, payload: payload(), startedIdentity: player,
            startedSelectionRevision: revision, startedReadSeq: seq))
        XCTAssertTrue(state.isLocalReadSupersededOnlyByPendingAvailable(stamp))
        _ = apply(&state, .beginPublicationStaging(target: 9))
        XCTAssertNil(state.latestPendingSelectedPlayerRead)
        _ = apply(&state, .deselectPlayer)
        XCTAssertEqual(state.pinnedPublicationId, 7)
        XCTAssertNil(state.selectedPlayer)
    }
}
