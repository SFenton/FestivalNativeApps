import Foundation
import Testing
import FestivalCore
@testable import FestivalUI

private actor BandPreviewFailureTransport: HTTPTransport {
    let offline: Bool

    init(offline: Bool) { self.offline = offline }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        if request.url?.path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        if offline { throw URLError(.notConnectedToInternet) }
        return HTTPResult(status: 503, data: Data(), headers: [
            ServiceFreezeReason.header: "scrape", "Retry-After": "30",
        ])
    }
}

@MainActor
@Test(arguments: [true, false])
func songBandPreviewPreservesServiceIssueClassification(offline: Bool) async throws {
    let client = try FestivalAPI(transport: BandPreviewFailureTransport(offline: offline))
    let session = FestivalSession(factory: { client })
    let state = await SongBandPreviewLoader.load(
        session: session, songId: "fixture-pulse", accountId: nil
    )
    guard case let .failed(issue)? = state else {
        Issue.record("Expected a classified band preview failure")
        return
    }
    #expect(issue == (offline ? .offline : .scrapeInProgress(retryAfter: 30)))
}

private actor HeldPublicationStageTransport: HTTPTransport {
    private var held: CheckedContinuation<HTTPResult, Error>?
    private var stageWaiter: CheckedContinuation<Void, Never>?
    private var coldWaiter: CheckedContinuation<Void, Never>?
    private var songsReads = 0
    private var shopReads = 0

    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":8,"publishedScrapeId":43,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/songs":
            songsReads += 1
            if songsReads == 1 {
                return try await withCheckedThrowingContinuation { continuation in
                    held = continuation
                    stageWaiter?.resume()
                    stageWaiter = nil
                }
            }
            notifyColdReads()
            return songs()
        case "/api/shop":
            shopReads += 1
            notifyColdReads()
            return HTTPResult(status: 200, data: Data(#"{"count":0,"songs":[]}"#.utf8),
                              headers: ["X-FST-Publication-Id": "8"])
        default:
            throw FestivalAPIError.invalidResource
        }
    }

    private func songs() -> HTTPResult {
        HTTPResult(status: 200, data: Data("""
        {"count":1,"songs":[{"songId":"fixture-pulse","title":"Fixture","artist":"Fixture"}]}
        """.utf8), headers: ["X-FST-Publication-Id": "8"])
    }

    private func notifyColdReads() {
        guard shopReads >= 1 else { return }
        coldWaiter?.resume()
        coldWaiter = nil
    }

    func waitForStage() async {
        if held != nil { return }
        await withCheckedContinuation { stageWaiter = $0 }
    }

    func waitForColdReads() async {
        if shopReads >= 1 { return }
        await withCheckedContinuation { coldWaiter = $0 }
    }

    func releaseStage() {
        held?.resume(returning: songs())
        held = nil
    }

    func songsReadCount() -> Int { songsReads }
}

@MainActor
@Test(.timeLimit(.minutes(1)))
func coldCatalogAndShopAwaitAnActivePublicationStage() async throws {
    let transport = HeldPublicationStageTransport()
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(factory: { client })
    try await session.observe(publicationId: 7)
    try await session.observe(publicationId: 8)
    await transport.waitForStage()
    let catalog = Task { try await session.catalog() }
    let shop = Task { try await session.shop() }
    await transport.waitForColdReads()
    #expect(session.pendingPublicationId == 8)
    await transport.releaseStage()
    #expect(try await catalog.value.observedPublicationId == 8)
    #expect(try await shop.value.observedPublicationId == 8)
    #expect(await transport.songsReadCount() == 1)
    #expect(session.pendingPublicationId == nil)
}

#if os(iOS)
import UIKit

@MainActor
@Test func pageStateHostKeepsNonScrollingSlotsInsideSafeArea() {
    let host = UKPageStateHost()
    let banner = UIView()
    let state = UIView()
    host.setBanner(banner)
    host.setState(state)
    #expect(host.constraints.contains {
        $0.firstItem as? UIView === banner && $0.firstAttribute == .top
            && $0.secondItem as? UILayoutGuide === host.safeAreaLayoutGuide
    })
    #expect(host.constraints.contains {
        $0.firstItem as? UIView === state && $0.firstAttribute == .top
            && $0.secondItem as? UIView === banner && $0.secondAttribute == .bottom
    })
    host.setBanner(nil)
    #expect(host.constraints.contains {
        $0.isActive && $0.firstItem as? UIView === state && $0.firstAttribute == .top
            && $0.secondItem as? UILayoutGuide === host.safeAreaLayoutGuide
    })
    host.setState(nil)
    #expect(host.stateView == nil)
    #expect(state.superview == nil)
}
#endif
