import Foundation
import Testing
@testable import FestivalCore

private actor RecordingActionTransport: HTTPTransport {
    enum Mode: Sendable {
        case ok
        case appUpdateRequired
        case unexpectedError
    }

    private let mode: Mode
    private(set) var recordedRequests: [URLRequest] = []

    init(mode: Mode = .ok) {
        self.mode = mode
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        recordedRequests.append(request)
        let path = request.url?.path ?? ""
        if path == "/api/publication" {
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "contractVersion": 1,
                  "publicationId": 12,
                  "publishedScrapeId": 4,
                  "readyForPinning": true,
                  "pinningEnabled": true,
                  "unreadySurfaces": []
                }
                """.utf8),
                headers: ["Content-Type": "application/json"]
            )
        }
        switch mode {
        case .appUpdateRequired:
            return HTTPResult(
                status: 426,
                data: Data("""
                {
                  "errorCode": 2001,
                  "errorKey": "app_update_required",
                  "action": "update_app",
                  "minAppVersion": "2612.20.01"
                }
                """.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "Cache-Control": "no-store",
                ]
            )
        case .unexpectedError:
            return HTTPResult(
                status: 500,
                data: Data("""
                {
                  "errorCode": 1000,
                  "errorKey": "unexpected_error",
                  "action": "show_unexpected_error"
                }
                """.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "Cache-Control": "no-store",
                ]
            )
        case .ok:
            if path == "/api/songs" {
                return HTTPResult(
                    status: 200,
                    data: Data(#"{"count":0,"songs":[]}"#.utf8),
                    headers: [
                        "Content-Type": "application/json",
                        "X-FST-Publication-Id": "12",
                    ]
                )
            }
            if path == "/api/features" {
                return HTTPResult(
                    status: 200,
                    data: Data(#"{"feedback":true}"#.utf8),
                    headers: ["Content-Type": "application/json"]
                )
            }
            if path == "/api/account/search" || path == "/api/bands/search" {
                return HTTPResult(
                    status: 200,
                    data: Data(#"{"results":[]}"#.utf8),
                    headers: ["Content-Type": "application/json"]
                )
            }
            if path == "/api/feedback" {
                return HTTPResult(
                    status: 202,
                    data: Data(#"{"id":"0123456789abcdef0123456789abcdef"}"#.utf8),
                    headers: ["Content-Type": "application/json"]
                )
            }
            return HTTPResult(
                status: 200,
                data: Data("{}".utf8),
                headers: [
                    "Content-Type": "application/json",
                    "X-FST-Publication-Id": "12",
                ]
            )
        }
    }

    func requests() -> [URLRequest] { recordedRequests }
}

@Test func festivalAPIAttachesOptionalAppVersionToCallableEndpoints() async throws {
    let transport = RecordingActionTransport(mode: .ok)
    let client = try FestivalAPI(
        baseURL: URL(string: "https://example.test")!,
        transport: transport,
        appVersion: "2612.15.01"
    )

    _ = try await client.catalog()
    _ = try await client.readOperational(.features)
    _ = try await client.readOperational(.accountSearch(query: "C++", limit: 5))
    _ = try await client.readOperational(.bandSearch(query: "C++", pageSize: 10))
    _ = try await client.submitFeedback(
        FeedbackSubmission(
            kind: .bug,
            platform: .ios,
            title: "Test",
            description: "Desc",
            repro: nil,
            expected: nil,
            appVersion: "2612.15.01",
            clientInfo: nil
        ),
        attachments: []
    )

    let urls = await transport.requests().compactMap(\.url)
    #expect(urls.count == 6)
    for url in urls {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains(URLQueryItem(name: "appVersion", value: "2612.15.01")))
    }
    let searchURL = try #require(urls.first { $0.path == "/api/account/search" })
    #expect(searchURL.absoluteString.contains("q=C%2B%2B"))
}

@Test func festivalAPIDecodesAppUpdateActionErrorIntoServiceIssue() async throws {
    let transport = RecordingActionTransport(mode: .appUpdateRequired)
    let client = try FestivalAPI(
        baseURL: URL(string: "https://example.test")!,
        transport: transport,
        appVersion: "2612.15.01"
    )

    do {
        _ = try await client.catalog()
        Issue.record("Expected actionRequired error")
    } catch let error as FestivalAPIError {
        guard case let .actionRequired(payload, httpStatus) = error else {
            Issue.record("Unexpected error: \(error)")
            return
        }
        #expect(httpStatus == 426)
        #expect(payload.errorCode == 2001)
        #expect(payload.errorKey == "app_update_required")
        #expect(payload.action == .updateApp)
        #expect(payload.minAppVersion == "2612.20.01")

        let issue = ServiceIssue(error)
        #expect(issue == .appUpdateRequired(
            errorCode: 2001,
            errorKey: "app_update_required",
            minAppVersion: "2612.20.01"
        ))
        #expect(issue.title == "Update Required")
        #expect(!issue.retriesAutomatically)
    }
}

@Test func festivalAPIDecodesUnexpectedActionErrorIntoServiceIssue() async throws {
    let transport = RecordingActionTransport(mode: .unexpectedError)
    let client = try FestivalAPI(
        baseURL: URL(string: "https://example.test")!,
        transport: transport,
        appVersion: "2612.15.01"
    )

    do {
        _ = try await client.readOperational(.features)
        Issue.record("Expected actionRequired error")
    } catch let error as FestivalAPIError {
        guard case let .actionRequired(payload, httpStatus) = error else {
            Issue.record("Unexpected error: \(error)")
            return
        }
        #expect(httpStatus == 500)
        #expect(payload.errorCode == 1000)
        #expect(payload.errorKey == "unexpected_error")
        #expect(payload.action == .showUnexpectedError)

        let issue = ServiceIssue(error)
        #expect(issue == .unexpected(errorCode: 1000, errorKey: "unexpected_error"))
        #expect(issue.title == "Something Went Wrong")
        #expect(issue.message.contains("1000"))
        #expect(!issue.retriesAutomatically)
    }
}

@Test func feedbackErrorDecodesStructuredActionError() {
    let body = Data("""
    {
      "errorCode": 2001,
      "errorKey": "app_update_required",
      "action": "update_app",
      "minAppVersion": "2612.20.01"
    }
    """.utf8)
    let mapped = FeedbackError.forResponse(status: 426, data: body, retryAfter: nil)
    #expect(mapped == .actionRequired(ServiceActionError(
        errorCode: 2001,
        errorKey: "app_update_required",
        action: .updateApp,
        minAppVersion: "2612.20.01"
    )))
}

@Test func resolvedAppVersionValidatesBundleMarketingVersion() {
    #expect(FestivalAPI.resolvedAppVersion(
        from: ["CFBundleShortVersionString": "2612.15.01"]
    ) == "2612.15.01")
    #expect(FestivalAPI.resolvedAppVersion(
        from: ["CFBundleShortVersionString": "not-a-version"]
    ) == nil)
    #expect(FestivalAPI.resolvedAppVersion(from: nil) == nil)
}
