import XCTest
@testable import FestivalCore

final class OfflineRoutingPolicyTests: XCTestCase {
    func testSuggestionsDerivedDomainPrecedenceForBothSubjects() {
        for (request, artifact) in [(OfflineReadRequest.suggestions(.player(accountId: "p")), "p.scores"),
                                   (.suggestions(.band(bandId: "b")), "b.song_rows")] {
            XCTAssertEqual(request.requiredArtifacts, [artifact])
            func route(_ connectivity: SyncConnectivityState = .offline, suggestions: Bool = true,
                       scores: Bool = true, catalog: Int? = 7, publication: Int? = 7,
                       presence: OfflineEntityPresence = .selectedPack(artifacts: [artifact])) -> OfflineRoute {
                OfflineRoutingPolicy.route(request, .init(connectivity: connectivity, domains: [
                    .offlineSuggestions: .init(enabled: suggestions), .selectedProfileScores: .init(enabled: scores, committedPublicationId: publication),
                ], activeCatalogPublicationId: catalog, isSelectedSubject: true, presence: presence))
            }
            XCTAssertEqual(route(suggestions: false), .unavailable(.sync(.make(surface: .suggestions, reason: .syncDisabled(.offlineSuggestions)))))
            XCTAssertEqual(route(catalog: nil), .unavailable(.sync(.make(surface: .suggestions, reason: .notYetSynced(.songs)))))
            XCTAssertEqual(route(scores: false), .unavailable(.sync(.make(surface: .suggestions, reason: .syncDisabled(.selectedProfileScores)))))
            XCTAssertEqual(route(publication: nil), .unavailable(.sync(.make(surface: .suggestions, reason: .notYetSynced(.selectedProfileScores)))))
            XCTAssertEqual(route(presence: .selectedPack(artifacts: [])), .unavailable(.sync(.make(surface: .suggestions, reason: .notYetSynced(.selectedProfileScores)))))
            XCTAssertEqual(route(publication: 6), .unavailable(.publicationMismatchPaused(domain: .selectedProfileScores, catalogPub: 7, domainPub: 6)))
            XCTAssertEqual(route(), .local(stale: false))
            XCTAssertEqual(route(.online, suggestions: false), .live(fallback: .none))
        }
    }

    private func input(_ connectivity: SyncConnectivityState = .offline, enabled: Bool = true,
                       publication: Int? = 7, selected: Bool = false, presence: OfflineEntityPresence = .absent,
                       board: OfflineBoardCoverage? = nil, catalog: Int? = nil,
                       instruments: Set<Instrument>? = nil) -> OfflineRoutingInput {
        let domains = Dictionary(uniqueKeysWithValues: SyncDomainID.allCases.map {
            ($0, OfflineRoutingDomainState(enabled: enabled, committedPublicationId: publication,
                soloInstruments: $0 == .topSongLeaderboards ? instruments : nil))
        })
        return .init(connectivity: connectivity, domains: domains, liveObservedPublicationId: 7,
                     activeCatalogPublicationId: catalog, isSelectedSubject: selected, presence: presence, boardCoverage: board)
    }

    func testSelectedFailureIsScopedAndSummaryRetainsNotice() {
        let profile = OfflineReadRequest.playerProfile(accountId: "a")
        XCTAssertEqual(OfflineRoutingPolicy.route(profile, input(enabled: false, selected: true, presence: .summary)),
                       .summary(inlineSyncNotice: .make(surface: .selectedProfileScores, reason: .syncDisabled(.selectedProfileScores))))
        XCTAssertEqual(OfflineRoutingPolicy.route(profile, input(selected: true, presence: .summary)),
                       .summary(inlineSyncNotice: .make(surface: .selectedProfileScores, reason: .notYetSynced(.selectedProfileScores))))
        XCTAssertEqual(OfflineRoutingPolicy.route(.rivals(accountId: "a"), input(selected: true, presence: .selectedPack(artifacts: ["p.rivals_all"]))),
                       .local(stale: false))
    }

    func testBoardBoundariesAndCoveragePrecedence() {
        let board = OfflineReadRequest.songSoloBoard(songId: "s", instrument: .lead, page: 1, pageSize: 10, leeway: -5, purpose: .preview)
        let covered = OfflineBoardCoverage(hasCommittedRow: true, validRowCount: 200, isExhausted: false)
        XCTAssertEqual(OfflineRoutingPolicy.route(board, input(board: covered)), .local(stale: false))
        XCTAssertEqual(OfflineRoutingPolicy.route(board, input(board: .init(hasCommittedRow: true, validRowCount: 7, isExhausted: false))),
                       .local(stale: false))
        XCTAssertEqual(OfflineRoutingPolicy.route(board, input(.online, board: .init(hasCommittedRow: true, validRowCount: 7, isExhausted: false))),
                       .live(fallback: .none))
        XCTAssertEqual(OfflineRoutingPolicy.route(board, input(board: .init(hasCommittedRow: true, validRowCount: 0, isExhausted: true))),
                       .local(stale: false))
        let ninth = OfflineReadRequest.songSoloBoard(songId: "s", instrument: .lead, page: 9, pageSize: 25, leeway: nil, purpose: .preview)
        XCTAssertEqual(OfflineRoutingPolicy.route(ninth, input(.online)), .live(fallback: .none))
        XCTAssertEqual(OfflineRoutingPolicy.route(ninth, input()), .unavailable(.beyondTopN(limit: 10, requestedPage: 9)))
        XCTAssertEqual(OfflineRoutingPolicy.route(board, input(instruments: [.bass])),
                       .unavailable(.sync(.make(surface: .songLeaderboards, reason: .instrumentExcluded(.lead)))))
    }

    func testColdOfflineProvenanceIsStrict() {
        let scores = OfflineReadRequest.selectedPlayerScores(accountId: "a")
        let pack = OfflineEntityPresence.selectedPack(artifacts: ["p.scores"])
        XCTAssertEqual(OfflineRoutingPolicy.route(scores, input(selected: true, presence: pack)),
                       .unavailable(.sync(.make(surface: .songs, reason: .notYetSynced(.songs)))))
        XCTAssertEqual(OfflineRoutingPolicy.route(scores, input(selected: true, presence: pack, catalog: 6)),
                       .unavailable(.publicationMismatchPaused(domain: .selectedProfileScores, catalogPub: 6, domainPub: 7)))
        XCTAssertEqual(OfflineRoutingPolicy.route(scores, input(selected: true, presence: pack, catalog: 7)), .local(stale: false))
        XCTAssertFalse(SongRelatedPublicationPolicy.matchesLocalCommitted(catalogue: nil, related: nil))
        XCTAssertFalse(SongRelatedPublicationPolicy.matchesLocalCommitted(catalogue: 7, related: 6))
        XCTAssertTrue(SongRelatedPublicationPolicy.matchesLocalCommitted(catalogue: 7, related: 7))
    }

    func testPresenceAndOnlineOnly() {
        XCTAssertEqual(OfflineRoutingPolicy.route(.playerProfile(accountId: "a"), input()), .unavailable(.onlineOnly))
        XCTAssertEqual(OfflineRoutingPolicy.route(.playerBands(accountId: "a"), input(presence: .summary)),
                       .unavailable(.profileDetailRequiresConnection(.playerBands)))
        XCTAssertEqual(OfflineRoutingPolicy.route(.shop, input()), .local(stale: false))
        XCTAssertEqual(OfflineRoutingPolicy.route(.shop, input(publication: nil)),
                       .unavailable(.sync(.make(surface: .songs, reason: .notYetSynced(.songs)))))
        XCTAssertEqual(OfflineRoutingPolicy.route(.shop, input(.unknown)), .local(stale: false))
        XCTAssertEqual(OfflineRoutingPolicy.route(.shop, input(.unknown, publication: nil)), .live(fallback: .none))
        XCTAssertEqual(RankingsPagerState.localPageLimit(fetchedRowCount: 199), 8)
        XCTAssertEqual(RankingsPagerState.localPageLimit(fetchedRowCount: 0), 1)
    }

    func testProfileLagScopeAndPendingPublication() {
        let profile = OfflineReadRequest.playerProfile(accountId: "a")
        XCTAssertEqual(OfflineRoutingPolicy.route(profile, input(presence: .absent)), .unavailable(.onlineOnly))
        XCTAssertEqual(OfflineRoutingPolicy.route(profile, input(.online, presence: .absent)), .live(fallback: .none))
        XCTAssertEqual(OfflineRoutingPolicy.route(profile, input(.online, presence: .summary)), .live(fallback: .summary))
        XCTAssertEqual(OfflineRoutingPolicy.route(.playerScoreHistory(accountId: "a", songId: nil, instrument: nil), input(presence: .summary)),
                       .unavailable(.onlineOnly))
        XCTAssertEqual(OfflineRoutingPolicy.route(.bandRankHistory(bandId: "b"), input(presence: .summary)),
                       .unavailable(.profileDetailRequiresConnection(.bandRankHistory)))
        XCTAssertEqual(OfflineRoutingPolicy.route(.bandSongExtremes(bandId: "b"), input(presence: .summary)),
                       .unavailable(.profileDetailRequiresConnection(.bandExtremes)))
        let pending = OfflineRoutingInput(connectivity: .online, domains: [.songs: .init(enabled: true, committedPublicationId: 7)],
            liveObservedPublicationId: 7, pendingPublicationId: 8)
        XCTAssertEqual(OfflineRoutingPolicy.route(.catalog, pending), .live(fallback: .staleLocal))
        XCTAssertEqual(OfflineRoutingPolicy.route(.catalog, .init(connectivity: .offline,
            domains: [.songs: .init(enabled: true, committedPublicationId: 7)], liveObservedPublicationId: 8)), .local(stale: true))
    }

    func testExhaustionHonestEmptyAndScopePageLimit() {
        let request = OfflineReadRequest.globalRankings(scope: .instrument(.lead), rankBy: "totalscore", page: 1, pageSize: 25)
        XCTAssertEqual(OfflineRoutingPolicy.route(request, input(board: .init(hasCommittedRow: true, validRowCount: 0, isExhausted: true))),
                       .local(stale: false))
        for (fetched, pages) in [(0, 1), (1, 1), (25, 1), (26, 2), (175, 7), (176, 8), (200, 8), (500, 8)] {
            XCTAssertEqual(RankingsPagerState.localPageLimit(fetchedRowCount: fetched), pages)
        }
        let page = OfflineReadRequest.songBandBoard(songId: "s", bandType: .duets, page: 1, pageSize: 10, purpose: .preview)
        XCTAssertEqual(OfflineRoutingPolicy.route(page, input(board: .init(hasCommittedRow: true, validRowCount: 200, isExhausted: false), instruments: [.bass])),
                       .local(stale: false))
        XCTAssertEqual(OfflineRoutingPolicy.route(page, input(board: .init(hasCommittedRow: false, validRowCount: 200, isExhausted: false))),
                       .unavailable(.sync(.make(surface: .songLeaderboards, reason: .notYetSynced(.topSongLeaderboards)))))
        XCTAssertEqual(OfflineRoutingPolicy.route(.songBandBoard(songId: "s", bandType: .duets, page: 2, pageSize: 10, purpose: .preview), input()),
                       .unavailable(.beyondTopN(limit: 10, requestedPage: 2)))
    }

    func testComboSongBandBoardsAreOnlineOnly() {
        let board = OfflineBoardCoverage(hasCommittedRow: true, validRowCount: 200, isExhausted: false)
        let plain = OfflineReadRequest.songBandBoard(songId: "s", bandType: .duets, page: 1, pageSize: 10, purpose: .preview)
        let filtered = OfflineReadRequest.songBandBoard(songId: "s", bandType: .duets, combo: "03", page: 1, pageSize: 25)
        XCTAssertEqual(plain.domain(isSelectedSubject: false), .topSongLeaderboards)
        XCTAssertNil(filtered.domain(isSelectedSubject: false))
        XCTAssertEqual(OfflineRoutingPolicy.route(plain, input(board: board)), .local(stale: false))
        XCTAssertEqual(OfflineRoutingPolicy.route(filtered, input(board: board)), .unavailable(.profileDetailRequiresConnection(.bandSongLeaderboard)))
        XCTAssertEqual(OfflineRoutingPolicy.route(filtered, input(.online, board: board)), .live(fallback: .none))
    }

    func testSelectedScoreProvenanceNeverAcceptsRetainedLiveOffline() {
        XCTAssertFalse(SongRelatedPublicationPolicy.matchesRetained(catalogue: 7, related: 7, current: nil, committedCatalogue: 7, sourceIsLocal: false))
        XCTAssertTrue(SongRelatedPublicationPolicy.matchesRetained(catalogue: 7, related: 7, current: nil, committedCatalogue: 7, sourceIsLocal: true))
        XCTAssertFalse(SongRelatedPublicationPolicy.matchesRetained(catalogue: 7, related: 7, current: nil, committedCatalogue: nil, sourceIsLocal: true))
        XCTAssertFalse(SongRelatedPublicationPolicy.matchesRetained(catalogue: 7, related: 6, current: nil, committedCatalogue: 7, sourceIsLocal: true))
        XCTAssertFalse(SongRelatedPublicationPolicy.matchesRetained(catalogue: 7, related: 7, current: 8, committedCatalogue: 7, sourceIsLocal: true))
        XCTAssertTrue(SongRelatedPublicationPolicy.matchesRetained(catalogue: 8, related: 8, current: 8, committedCatalogue: 7, sourceIsLocal: false))
        XCTAssertTrue(SongRelatedPublicationPolicy.acceptsSelected(publication: 7, observed: 7, current: nil, pending: nil, sourceIsLocal: true))
        XCTAssertFalse(SongRelatedPublicationPolicy.acceptsSelected(publication: nil, observed: 7, current: nil, pending: nil, sourceIsLocal: true))
        XCTAssertFalse(SongRelatedPublicationPolicy.acceptsSelected(publication: 7, observed: 7, current: 8, pending: nil, sourceIsLocal: true))
        XCTAssertFalse(SongRelatedPublicationPolicy.acceptsSelected(publication: 7, observed: 7, current: 7, pending: 8, sourceIsLocal: true))
        XCTAssertFalse(SongRelatedPublicationPolicy.acceptsSelected(publication: 7, observed: 7, current: nil, pending: nil, sourceIsLocal: false))
        // Saved scores belong with saved songs of the same publication, also while a newer one is prepared.
        XCTAssertTrue(SongRelatedPublicationPolicy.acceptsSelected(publication: 7, observed: 7, current: nil, pending: 8, sourceIsLocal: true, savedCatalogue: 7))
        XCTAssertFalse(SongRelatedPublicationPolicy.acceptsSelected(publication: 6, observed: 6, current: nil, pending: 8, sourceIsLocal: true, savedCatalogue: 7))
        XCTAssertFalse(SongRelatedPublicationPolicy.acceptsSelected(publication: 7, observed: 7, current: 8, pending: nil, sourceIsLocal: true, savedCatalogue: 7))
        XCTAssertFalse(SongRelatedPublicationPolicy.acceptsSelected(publication: 7, observed: 7, current: nil, pending: 8, sourceIsLocal: false, savedCatalogue: 7))
    }

    func testColdLaunchCatalogProvenanceRequiresMatchingActiveCatalog() {
        let domains: [SyncDomainID: OfflineRoutingDomainState] = [
            .songs: .init(enabled: true, committedPublicationId: 124),
            .selectedProfileScores: .init(enabled: true, committedPublicationId: 123),
            .topGlobalLeaderboards: .init(enabled: true, committedPublicationId: 123),
        ]
        let board = OfflineBoardCoverage(hasCommittedRow: true, validRowCount: 200, isExhausted: false)
        let pack = OfflineEntityPresence.selectedPack(artifacts: ["p.scores", "p.rankings", "p.rank_history", "p.bands"])
        let profile = OfflineReadRequest.playerProfile(accountId: "a")
        let ranking = OfflineReadRequest.selectedPlayerRanking(accountId: "a")
        let globalRank = OfflineReadRequest.playerRankRow(scope: .instrument(.lead), accountId: "a", rankBy: "totalscore")

        // Cold launch offline with mismatched active catalogue (124 vs committed 123): stale.
        let mismatchedOffline = OfflineRoutingInput(
            connectivity: .offline, domains: domains,
            activeCatalogPublicationId: 124,
            isSelectedSubject: true, presence: pack, boardCoverage: board
        )
        XCTAssertEqual(OfflineRoutingPolicy.route(profile, mismatchedOffline), .local(stale: true))
        XCTAssertEqual(OfflineRoutingPolicy.route(ranking, mismatchedOffline), .local(stale: true))
        XCTAssertEqual(OfflineRoutingPolicy.route(globalRank, mismatchedOffline), .local(stale: true))
        XCTAssertEqual(OfflineRoutingPolicy.route(.catalog, mismatchedOffline), .local(stale: false))

        // Cold launch online with mismatched active catalogue: route live with staleLocal fallback.
        let mismatchedOnline = OfflineRoutingInput(
            connectivity: .online, domains: domains,
            activeCatalogPublicationId: 124,
            isSelectedSubject: true, presence: pack, boardCoverage: board
        )
        XCTAssertEqual(OfflineRoutingPolicy.route(profile, mismatchedOnline), .live(fallback: .staleLocal))
        XCTAssertEqual(OfflineRoutingPolicy.route(ranking, mismatchedOnline), .live(fallback: .staleLocal))
        XCTAssertEqual(OfflineRoutingPolicy.route(globalRank, mismatchedOnline), .live(fallback: .staleLocal))

        // Cold launch with missing active catalogue (nil): stale offline, live online.
        let missingCatalogOffline = OfflineRoutingInput(
            connectivity: .offline, domains: domains,
            activeCatalogPublicationId: nil,
            isSelectedSubject: true, presence: pack, boardCoverage: board
        )
        XCTAssertEqual(OfflineRoutingPolicy.route(profile, missingCatalogOffline), .local(stale: true))
        XCTAssertEqual(OfflineRoutingPolicy.route(ranking, missingCatalogOffline), .local(stale: true))
        XCTAssertEqual(OfflineRoutingPolicy.route(globalRank, missingCatalogOffline), .local(stale: true))

        let missingCatalogOnline = OfflineRoutingInput(
            connectivity: .online, domains: domains,
            activeCatalogPublicationId: nil,
            isSelectedSubject: true, presence: pack, boardCoverage: board
        )
        XCTAssertEqual(OfflineRoutingPolicy.route(ranking, missingCatalogOnline), .live(fallback: .staleLocal))

        // Matching cold catalogue (123 == 123): fresh local.
        let matchingOffline = OfflineRoutingInput(
            connectivity: .offline, domains: domains,
            activeCatalogPublicationId: 123,
            isSelectedSubject: true, presence: pack, boardCoverage: board
        )
        XCTAssertEqual(OfflineRoutingPolicy.route(profile, matchingOffline), .local(stale: false))
        XCTAssertEqual(OfflineRoutingPolicy.route(ranking, matchingOffline), .local(stale: false))
        XCTAssertEqual(OfflineRoutingPolicy.route(globalRank, matchingOffline), .local(stale: false))
    }

    func testOnlineStalePagedBoardsTryLiveAndFallbackClampsOnlyExhaustedBoards() {
        let requests: [OfflineReadRequest] = [
            .globalRankings(scope: .instrument(.lead), rankBy: "totalscore", page: 2, pageSize: 25),
            .globalRankings(scope: .combo(RankingCombo(instruments: [.lead, .bass])!), rankBy: "totalscore", page: 2, pageSize: 25),
            .bandRankings(bandType: .duets, comboId: nil, rankBy: "totalscore", page: 2, pageSize: 25),
            .songSoloBoard(songId: "s", instrument: .lead, page: 1, pageSize: 10, leeway: -5, purpose: .preview),
            .songBandBoard(songId: "s", bandType: .duets, page: 1, pageSize: 10, purpose: .preview),
        ]
        for (index, request) in requests.enumerated() {
            let exhausted = OfflineBoardCoverage(hasCommittedRow: true, validRowCount: 10, isExhausted: true)
            let truncated = OfflineBoardCoverage(hasCommittedRow: true, validRowCount: 10, isExhausted: false)
            let stale = OfflineRoutingInput(connectivity: .online, domains: input().domains, liveObservedPublicationId: 8,
                boardCoverage: exhausted)
            XCTAssertEqual(OfflineRoutingPolicy.route(request, stale), .live(fallback: .staleLocal))
            XCTAssertEqual(OfflineRoutingPolicy.offlineFallbackPage(for: request, from: stale), 1)
            let limited = OfflineRoutingInput(connectivity: .online, domains: input().domains, liveObservedPublicationId: 8,
                boardCoverage: truncated)
            XCTAssertEqual(OfflineRoutingPolicy.route(request, limited), .live(fallback: .staleLocal))
            if index >= 3 { XCTAssertEqual(OfflineRoutingPolicy.offlineFallbackPage(for: request, from: limited), 1) }
            else { XCTAssertNil(OfflineRoutingPolicy.offlineFallbackPage(for: request, from: limited)) }
            let offline = OfflineRoutingInput(connectivity: .offline, domains: input().domains, liveObservedPublicationId: 7, boardCoverage: truncated)
            if index == 3 { XCTAssertEqual(OfflineRoutingPolicy.route(request, offline), .local(stale: false)) }
            else if index == 4 { XCTAssertEqual(OfflineRoutingPolicy.route(request, offline), .local(stale: false)) }
            else { XCTAssertEqual(OfflineRoutingPolicy.route(request, offline), .unavailable(.beyondTopN(limit: 200, requestedPage: 2, leewayTruncated: true))) }
        }
    }

    func testFullSongBoardsAreOnlineOnlyBeforeDomainCheck() {
        let solo = OfflineReadRequest.songSoloBoard(songId: "s", instrument: .lead, page: 1, pageSize: 25, leeway: nil)
        let band = OfflineReadRequest.songBandBoard(songId: "s", bandType: .duets, page: 1, pageSize: 25)
        XCTAssertNil(solo.domain(isSelectedSubject: false))
        XCTAssertNil(band.domain(isSelectedSubject: false))
        XCTAssertEqual(OfflineRoutingPolicy.route(solo, .init(connectivity: .offline)), .unavailable(.profileDetailRequiresConnection(.soloSongLeaderboard)))
        XCTAssertEqual(OfflineRoutingPolicy.route(band, .init(connectivity: .offline)), .unavailable(.profileDetailRequiresConnection(.bandSongLeaderboard)))
        XCTAssertEqual(OfflineRoutingPolicy.route(solo, .init(connectivity: .online)), .live(fallback: .none))
        XCTAssertEqual(OfflineRoutingPolicy.route(band, .init(connectivity: .online)), .live(fallback: .none))
        XCTAssertEqual(OfflineUnavailability.profileDetailRequiresConnection(.soloSongLeaderboard).title, "Full Leaderboard Available Online")
        XCTAssertEqual(OfflineUnavailability.profileDetailRequiresConnection(.bandSongLeaderboard).identifier, "fst.band-song-leaderboard.offline")
    }

    func testOfflineSoloPreviewClampsExhaustedPageBeforeLeewayException() {
        let exhaustedPage2 = OfflineReadRequest.songSoloBoard(
            songId: "s", instrument: .lead, page: 2, pageSize: 5, leeway: 0, purpose: .preview
        )
        let exhaustedInput = OfflineRoutingInput(
            connectivity: .offline, domains: input().domains, liveObservedPublicationId: 7,
            boardCoverage: .init(hasCommittedRow: true, validRowCount: 3, isExhausted: true)
        )
        XCTAssertEqual(OfflineRoutingPolicy.route(exhaustedPage2, exhaustedInput), .localClampedPage(1, stale: false))

        let truncatedPage1 = OfflineReadRequest.songSoloBoard(
            songId: "s", instrument: .lead, page: 1, pageSize: 10, leeway: 0, purpose: .preview
        )
        let truncatedInput = OfflineRoutingInput(
            connectivity: .offline, domains: input().domains, liveObservedPublicationId: 7,
            boardCoverage: .init(hasCommittedRow: true, validRowCount: 3, isExhausted: false)
        )
        XCTAssertEqual(OfflineRoutingPolicy.route(truncatedPage1, truncatedInput), .local(stale: false))
    }
}
