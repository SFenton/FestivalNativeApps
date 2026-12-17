import Foundation
import Testing
@testable import FestivalCore

@Test func retryAfterParsesDeltaSecondsAndBoundsTheResult() {
    let now = Date(timeIntervalSince1970: 1_000)
    #expect(RetryAfter.seconds(nil, now: now) == 60)
    #expect(RetryAfter.seconds("0", now: now) == 1)
    #expect(RetryAfter.seconds("37", now: now) == 37)
    #expect(RetryAfter.seconds("9999", now: now) == 300)
    #expect(RetryAfter.seconds("not-a-date", now: now) == 60)
}

@Test func retryAfterParsesHTTPDatesRelativeToNow() {
    let now = Date(timeIntervalSince1970: 784_380_617)
    #expect(RetryAfter.seconds(
        "Wed, 09 Nov 1994 11:33:17 GMT", now: now
    ) == 180)
    #expect(RetryAfter.seconds(
        "Wed, 09 Nov 1994 11:33:06 GMT", now: now
    ) == 169)
    #expect(RetryAfter.seconds(
        "Wed, 09 Nov 1994 11:38:17 GMT", now: now
    ) == 300)
}
