import Foundation
import FestivalCore

// MARK: - Player score history

extension FestivalSession {
    /// Load the selected/viewed player's tracked score history for one chart.
    ///
    /// - Parameters:
    ///   - accountId: Player whose history to read (usually `selectedPlayer`).
    ///   - songId: Catalog song identifier.
    ///   - instrument: Solo chart.
    /// - Returns: Validated rows (possibly empty), sync/registration state and freshness.
    /// - Throws: Client configuration, transport, decoding or publication errors.
    func playerHistory(
        accountId: String, songId: String, instrument: Instrument
    ) async throws -> PlayerHistoryPayload {
        let selected = selectedPlayer?.accountId == accountId
        let request = OfflineReadRequest.playerScoreHistory(accountId: accountId, songId: songId, instrument: instrument)
        let decision = await offlineRoute(request, selected: selected)
        if case let .local(stale) = decision.route, let publication = decision.publicationId,
           let response = try await dataRouter.document(PlayerHistoryResponse.self, key: "p:\(accountId)", artifact: "p.score_history") {
            return .init(response: response, state: .available, publicationId: publication, observedPublicationId: publication, isStale: stale)
        }
        if case let .unavailable(issue) = decision.route { throw OfflineRoutingError.unavailable(issue) }
        try guardOfflineMiss(request, selected: selected)
        var usedLocal = false
        let payload = try await routedLive(fallback: offlineFallback(decision), local: {
            guard let publication = decision.publicationId,
                  let response = try await self.dataRouter.document(PlayerHistoryResponse.self, key: "p:\(accountId)", artifact: "p.score_history") else { return nil }
            usedLocal = true
            return .init(response: response, state: .available, publicationId: publication, observedPublicationId: publication, isStale: true)
        }) { try await self.client().playerHistory(
            accountId: accountId, songId: songId, instrument: instrument
        ) }
        if !usedLocal { try await observe(publicationId: payload.observedPublicationId) }
        return payload
    }
}
