import XCTest
@testable import FestivalCore

final class RankingSnapshotReconciliationTests: XCTestCase {
    private let request = OfflineReadRequest.globalRankings(scope: .instrument(.lead), rankBy: "totalscore", page: 2, pageSize: 25)
    private let soloPreviewRequest = OfflineReadRequest.songSoloBoard(songId: "song-1", instrument: .lead, page: 1, pageSize: 10, leeway: nil, purpose: .preview)
    private let soloFullRequest = OfflineReadRequest.songSoloBoard(songId: "song-1", instrument: .lead, page: 2, pageSize: 25, leeway: nil, purpose: .full)
    private let bandPreviewRequest = OfflineReadRequest.songBandBoard(songId: "song-1", bandType: .duets, combo: nil, page: 2, pageSize: 5, purpose: .preview)
    private let bandFullRequest = OfflineReadRequest.songBandBoard(songId: "song-1", bandType: .duets, combo: nil, page: 2, pageSize: 25, purpose: .full)

    private func input(_ connectivity: SyncConnectivityState = .offline, publication: Int = 7, pending: Int? = nil,
                       count: Int = 200, enabled: Bool = true) -> OfflineRoutingInput {
        .init(connectivity: connectivity, domains: [.topGlobalLeaderboards: .init(enabled: enabled, committedPublicationId: publication)],
              liveObservedPublicationId: publication, pendingPublicationId: pending,
              boardCoverage: .init(hasCommittedRow: true, validRowCount: count, isExhausted: count < 200))
    }

    private func songBoardInput(_ connectivity: SyncConnectivityState = .offline, publication: Int = 7, pending: Int? = nil,
                                coverage: OfflineBoardCoverage = .init(hasCommittedRow: true, validRowCount: 50, isExhausted: true),
                                enabled: Bool = true) -> OfflineRoutingInput {
        .init(connectivity: connectivity,
              domains: [.topSongLeaderboards: .init(enabled: enabled, committedPublicationId: publication, soloInstruments: [.lead])],
              liveObservedPublicationId: publication, pendingPublicationId: pending,
              boardCoverage: coverage)
    }

    func testRolloverShrinkageClearAndBoundedReread() {
        let facts = RankingSnapshotFacts(publicationId: 7, localRowCount: 10, totalRanked: 500, servedPage: 2, pageSize: 25)
        XCTAssertEqual(RankingSnapshotReconciliation.reconcile(request: request, postReadInput: input(), facts: facts, rereadsLeft: 1),
                       .rereadLocal(page: 1, stale: false))
        XCTAssertEqual(RankingSnapshotReconciliation.reconcile(request: request, postReadInput: input(), facts: facts, rereadsLeft: 0),
                       .unavailable(.sync(.make(surface: .globalLeaderboards, reason: .notYetSynced(.topGlobalLeaderboards)))))
        XCTAssertEqual(RankingSnapshotReconciliation.reconcile(request: request, postReadInput: input(.online, pending: 8), facts: facts, rereadsLeft: 1),
                       .fallthroughLive(fallbackPage: 1))
        XCTAssertEqual(RankingSnapshotReconciliation.reconcile(request: request, postReadInput: input(), facts: nil, rereadsLeft: 1),
                       .unavailable(.sync(.make(surface: .globalLeaderboards, reason: .notYetSynced(.topGlobalLeaderboards)))))
    }

    func testConsecutiveRolloversExhaustingRereadBudgetNeverAdoptWrongPage() {
        // Request page 3: initial clamp served page 2 -> rollover 1 expands to 3 pages -> reread page 3 ->
        // rollover 2 shrinks to 1 page -> reread returned empty page 3 with rereadsLeft == 0!
        let page3Request = OfflineReadRequest.globalRankings(scope: .instrument(.lead), rankBy: "totalscore", page: 3, pageSize: 25)
        let expandedFacts = RankingSnapshotFacts(publicationId: 8, localRowCount: 75, totalRanked: 75, servedPage: 2, pageSize: 25)
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcile(request: page3Request, postReadInput: input(.offline, publication: 8, count: 75), facts: expandedFacts, rereadsLeft: 1),
            .rereadLocal(page: 3, stale: false)
        )
        let secondRolloverShrunkFacts = RankingSnapshotFacts(publicationId: 9, localRowCount: 20, totalRanked: 20, servedPage: 3, pageSize: 25)
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcile(request: page3Request, postReadInput: input(.offline, publication: 9, count: 20), facts: secondRolloverShrunkFacts, rereadsLeft: 0),
            .unavailable(.sync(.make(surface: .globalLeaderboards, reason: .notYetSynced(.topGlobalLeaderboards))))
        )
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcile(request: page3Request, postReadInput: input(.online, publication: 9, count: 20), facts: secondRolloverShrunkFacts, rereadsLeft: 0),
            .fallthroughLive(fallbackPage: nil)
        )

        // Same invariant holds for song band preview boards on consecutive rollovers.
        let songPage2 = OfflineReadRequest.songBandBoard(songId: "song-1", bandType: .duets, combo: nil, page: 2, pageSize: 5, purpose: .preview)
        let songShrunkFacts = SongBoardSnapshotFacts(
            publicationId: 9,
            coverage: .init(hasCommittedRow: true, validRowCount: 4, isExhausted: true),
            servedPage: 2,
            pageSize: 5
        )
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcileSongBoard(request: songPage2, postReadInput: songBoardInput(.offline, publication: 9), facts: songShrunkFacts, rereadsLeft: 0),
            .unavailable(.sync(.make(surface: .songLeaderboards, reason: .notYetSynced(.topSongLeaderboards))))
        )
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcileSongBoard(request: songPage2, postReadInput: songBoardInput(.online, publication: 9), facts: songShrunkFacts, rereadsLeft: 0),
            .fallthroughLive(fallbackPage: nil)
        )
    }

    func testInitialClampedPageTurningStaleOnlineCarriesFallbackPage() {
        let clampedFacts = RankingSnapshotFacts(publicationId: 7, localRowCount: 10, totalRanked: 10, servedPage: 1, pageSize: 25)
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcile(
                request: request,
                postReadInput: input(.online, publication: 8, pending: 8),
                facts: clampedFacts,
                rereadsLeft: 1
            ),
            .fallthroughLive(fallbackPage: 1)
        )
    }

    func testRolloverExpansionReReadsRequestedPageAndAcceptsWhenMatched() {
        let expandedFacts = RankingSnapshotFacts(publicationId: 7, localRowCount: 60, totalRanked: 60, servedPage: 1, pageSize: 25)
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcile(request: request, postReadInput: input(.offline), facts: expandedFacts, rereadsLeft: 1),
            .rereadLocal(page: 2, stale: false)
        )
        let matchedFacts = RankingSnapshotFacts(publicationId: 7, localRowCount: 60, totalRanked: 60, servedPage: 2, pageSize: 25)
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcile(request: request, postReadInput: input(.offline), facts: matchedFacts, rereadsLeft: 0),
            .accept(stale: false)
        )
    }

    func testSongSoloAndBandBoardRolloverClampingTruncationAndStaleFallthrough() {
        let shrunk = SongBoardSnapshotFacts(
            publicationId: 8,
            coverage: .init(hasCommittedRow: true, validRowCount: 4, isExhausted: true),
            servedPage: 2,
            pageSize: 5
        )
        // Full song boards always require a connection offline and never fall back to local snapshots online.
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcileSongBoard(request: soloFullRequest, postReadInput: songBoardInput(.offline, publication: 8), facts: shrunk, rereadsLeft: 1),
            .unavailable(.profileDetailRequiresConnection(.soloSongLeaderboard))
        )
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcileSongBoard(request: bandFullRequest, postReadInput: songBoardInput(.offline, publication: 8), facts: shrunk, rereadsLeft: 1),
            .unavailable(.profileDetailRequiresConnection(.bandSongLeaderboard))
        )
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcileSongBoard(request: soloFullRequest, postReadInput: songBoardInput(.online, publication: 8, pending: 9), facts: shrunk, rereadsLeft: 1),
            .fallthroughLive(fallbackPage: nil)
        )

        // Band preview board clamps shrunk exhausted pages and carries fallbackPage when stale online.
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcileSongBoard(request: bandPreviewRequest, postReadInput: songBoardInput(.offline, publication: 8), facts: shrunk, rereadsLeft: 1),
            .rereadLocal(page: 1, stale: false)
        )
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcileSongBoard(request: bandPreviewRequest, postReadInput: songBoardInput(.online, publication: 8, pending: 9), facts: shrunk, rereadsLeft: 1),
            .fallthroughLive(fallbackPage: 1)
        )

        // Solo preview board accepts leeway-truncated rows offline (R13 preview exception) and keeps page 1 fallback online.
        let soloTruncated = SongBoardSnapshotFacts(
            publicationId: 8,
            coverage: .init(hasCommittedRow: true, validRowCount: 6, isExhausted: false),
            servedPage: 1,
            pageSize: 10
        )
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcileSongBoard(request: soloPreviewRequest, postReadInput: songBoardInput(.offline, publication: 8), facts: soloTruncated, rereadsLeft: 1),
            .accept(stale: false)
        )
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcileSongBoard(request: soloPreviewRequest, postReadInput: songBoardInput(.online, publication: 8, pending: 9), facts: soloTruncated, rereadsLeft: 1),
            .fallthroughLive(fallbackPage: 1)
        )

        // Non-exhausted band preview board with fewer rows than page 2 MUST NOT clamp or offer fallbackPage.
        let bandTruncated = SongBoardSnapshotFacts(
            publicationId: 8,
            coverage: .init(hasCommittedRow: true, validRowCount: 4, isExhausted: false),
            servedPage: 2,
            pageSize: 5
        )
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcileSongBoard(request: bandPreviewRequest, postReadInput: songBoardInput(.offline, publication: 8), facts: bandTruncated, rereadsLeft: 1),
            .unavailable(.beyondTopN(limit: OfflineSyncLimits.songTopN, requestedPage: 2, leewayTruncated: true))
        )
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcileSongBoard(request: bandPreviewRequest, postReadInput: songBoardInput(.online, publication: 8, pending: 9), facts: bandTruncated, rereadsLeft: 1),
            .fallthroughLive(fallbackPage: nil)
        )

        // Cleared mid-read offline returns unavailable.
        XCTAssertEqual(
            RankingSnapshotReconciliation.reconcileSongBoard(request: bandPreviewRequest, postReadInput: songBoardInput(.offline, publication: 8), facts: nil, rereadsLeft: 1),
            .unavailable(.sync(.make(surface: .songLeaderboards, reason: .notYetSynced(.topSongLeaderboards))))
        )
    }
}
