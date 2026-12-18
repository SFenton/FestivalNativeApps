import Testing
import Observation
@testable import FestivalCore
@testable import FestivalUI

@Suite("Session sync revisions")
@MainActor
struct FestivalSessionSyncRevisionTests {
    private final class Count: @unchecked Sendable { var value = 0 }

    @Test func distinctCountersAndOrderedTokens() {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let initial = session.syncToken(for: [.songs, .shop, .selectedPlayerScores, .selectedBandScores, .offlineData, .publication])
        #expect(initial.values == [0, 0, 0, 0, 0, 0])
        session.bumpSyncRevisions([.shop, .selectedPlayerScores])
        #expect(session.syncToken(for: [.songs, .shop, .selectedPlayerScores, .selectedBandScores, .offlineData, .publication]).values == [0, 1, 1, 0, 0, 0])
        session.bumpSyncRevisions([.publication, .songs, .offlineData])
        #expect(session.syncToken(for: [.songs, .shop, .selectedPlayerScores, .selectedBandScores, .offlineData, .publication]).values == [1, 1, 1, 0, 1, 1])
    }

    @Test func observationsAreIsolatedByRequestedDomain() {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let shopNotifications = Count()
        withObservationTracking {
            _ = session.syncToken(for: [.shop])
        } onChange: { shopNotifications.value += 1 }
        session.bumpSyncRevisions([.songs])
        #expect(shopNotifications.value == 0)
        session.bumpSyncRevisions([.shop])
        #expect(shopNotifications.value == 1)
    }
}
