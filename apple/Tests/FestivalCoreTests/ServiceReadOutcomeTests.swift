import Foundation
import Testing
@testable import FestivalCore

@Test func serviceReadOutcomesRemainDistinct() {
    #expect(ServiceReadOutcome.classify(HTTPResult(status: 200, data: Data([1]))) == .content)
    #expect(ServiceReadOutcome.classify(HTTPResult(status: 204, data: Data())) == .empty)
    #expect(ServiceReadOutcome.classify(HTTPResult(status: 202, data: Data())) == .syncing)
    #expect(ServiceReadOutcome.classify(HTTPResult(
        status: 503, data: Data(), headers: [ServiceFreezeReason.header: "publish"]
    )) == .transientFreeze)
    #expect(ServiceReadOutcome.classify(FestivalAPIError.httpStatus(404)) == .notFound)
    #expect(ServiceReadOutcome.classify(URLError(.notConnectedToInternet)) == .offline)
    #expect(ServiceReadOutcome.classify(FestivalAPIError.invalidResponse) == .failed)
}

@Test func onlyCommitPublishAndPublicationConflictAreFastRetryable() {
    for reason in ["publication-commit", "publication-commit-deferred", "publish"] {
        #expect(ServiceReadOutcome.isFastRetryable(HTTPResult(
            status: 503, data: Data(), headers: [ServiceFreezeReason.header: reason]
        )))
    }
    for reason in ["scrape", "post-process", "maintenance"] {
        #expect(!ServiceReadOutcome.isFastRetryable(HTTPResult(
            status: 503, data: Data(), headers: [ServiceFreezeReason.header: reason]
        )))
    }
    #expect(ServiceReadOutcome.isFastRetryable(HTTPResult(
        status: 409, data: Data(#"{"status":"publication_changed"}"#.utf8)
    )))
}
