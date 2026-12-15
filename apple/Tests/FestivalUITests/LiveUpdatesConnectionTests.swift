import Testing
@testable import FestivalUI

@Test func syncHintReconnectUsesFullJitterAndExplicitReset() {
    var backoff = SyncHintReconnectBackoff()
    #expect(backoff.next(randomUnit: 0) == .seconds(0.25))
    #expect(backoff.next(randomUnit: 0) == .seconds(1))
    #expect(backoff.next(randomUnit: 1) == .seconds(4))
    backoff.reset()
    #expect(backoff.next(randomUnit: 1) == .seconds(3))
}

@Test func liveConnectionRequiresExplicitLoopbackHintOptIn() {
    #expect(!PublicationLiveConnection.isEnabled(environment: [
        "FST_API_BASE_URL": "http://127.0.0.1:8765"
    ]))
    #expect(PublicationLiveConnection.isEnabled(environment: [
        "FST_API_BASE_URL": "http://127.0.0.1:8765",
        "FST_LIVE_SYNC_HINTS": "1",
    ]))
}

