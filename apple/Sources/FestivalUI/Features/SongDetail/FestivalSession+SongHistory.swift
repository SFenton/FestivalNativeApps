import Foundation
import FestivalCore

// MARK: - Song score history (every instrument)

extension FestivalSession {
    /// Load a player's tracked score history for one song on every instrument (the
    /// song page's Score History section, web `playerHistoryQueryOptions`).
    ///
    /// - Parameters:
    ///   - accountId: Player whose history to read (the selected player).
    ///   - songId: Catalog song identifier.
    /// - Returns: Validated rows (possibly empty), sync/registration state and freshness.
    /// - Throws: Client configuration, transport, decoding or publication errors.
    func songHistory(accountId: String, songId: String) async throws -> PlayerHistoryPayload {
        let selected = selectedPlayer?.accountId == accountId
        let request = OfflineReadRequest.playerScoreHistory(accountId: accountId, songId: songId, instrument: nil)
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
        }) { try await self.client().songHistory(accountId: accountId, songId: songId) }
        if !usedLocal { try await observe(publicationId: payload.observedPublicationId) }
        return payload
    }
}
