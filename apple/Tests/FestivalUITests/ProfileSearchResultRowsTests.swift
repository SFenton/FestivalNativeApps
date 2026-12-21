#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

/// Build a validated available payload for one synthetic account.
///
/// - Parameter accountId: Fixture account ID owning the payload.
/// - Returns: An available payload whose profile belongs to `accountId`.
private func payload(for accountId: String) throws -> PlayerProfilePayload {
    let profile = try JSONDecoder().decode(PlayerProfileResponse.self, from: Data("""
    {"accountId":"\(accountId)","displayName":"Name \(accountId)","totalScores":0,"scores":[]}
    """.utf8))
    return PlayerProfilePayload(
        profile: profile, state: .available, publicationId: 7, observedPublicationId: 7
    )
}

/// A view that survives an account change (Statistics root after a switch) must
/// never draw the previous account's payload under the new account's identity.
@Test func profilePhaseNeverShowsAnotherAccountsPayload() throws {
    let phase = PlayerProfilePhase.available(try payload(for: "fixture-player-1"))

    guard case .loading = phase.shown(for: "fixture-player-2") else {
        Issue.record("Another account's payload was shown instead of loading")
        return
    }
    guard case let .available(own) = phase.shown(for: "fixture-player-1") else {
        Issue.record("The matching account's payload was hidden")
        return
    }
    #expect(own.profile.accountId == "fixture-player-1")
    // Account keys compare case-insensitively, matching `validate(requestedAccountId:)`.
    guard case .available = phase.shown(for: "FIXTURE-PLAYER-1") else {
        Issue.record("A case-only difference hid the matching account")
        return
    }
    guard case .syncing = PlayerProfilePhase.syncing.shown(for: "fixture-player-2") else {
        Issue.record("Non-payload phases must pass through unchanged")
        return
    }
}
#endif
