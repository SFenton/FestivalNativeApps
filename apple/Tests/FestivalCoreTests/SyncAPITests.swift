import CryptoKit
import Foundation
import Testing
@testable import FestivalCore

private actor SyncRecordingTransport: HTTPTransport {
    private(set) var requests: [URLRequest] = []
    let status: Int
    let data: Data
    let headers: [String: String]

    init(status: Int, data: Data, headers: [String: String] = [:]) {
        self.status = status
        self.data = data
        self.headers = headers
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        requests.append(request)
        return HTTPResult(status: status, data: data, headers: headers)
    }

    func lastRequest() -> URLRequest? { requests.last }
}

@Test func syncManifestBuildsStrictKeylessBulkRequestAndHandles304() async throws {
    let transport = SyncRecordingTransport(status: 304, data: Data())
    let client = try FestivalAPI(transport: transport)
    let result = try await client.syncManifest(
        appVersion: "2612.13.01", cursor: "s1.abc", etag: "\"old\"",
        allowsCellular: true
    )
    guard case .notModified = result else {
        Issue.record("Expected a not-modified result")
        return
    }
    let request = try #require(await transport.lastRequest())
    #expect(request.url?.path == "/api/sync")
    #expect(request.url?.query?.contains("appVersion=2612.13.01") == true)
    #expect(request.value(forHTTPHeaderField: "If-None-Match") == "\"old\"")
    #expect(request.allowsExpensiveNetworkAccess)
    #expect(!request.allowsConstrainedNetworkAccess)
    #expect(request.timeoutInterval == 15)
    #expect(request.value(forHTTPHeaderField: "X-API-Key") == nil)
}

@Test func syncArtworkUsesValidatedSHAAndImmutableCacheHeaders() async throws {
    let png = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    let sha = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
    let transport = SyncRecordingTransport(
        status: 200, data: png, headers: ["Content-Type": "image/png"]
    )
    let client = try FestivalAPI(transport: transport)
    let result = try await client.syncArtwork(
        sha256: sha, raw: "cover.png", allowsCellular: false
    )
    #expect(result.data == png)
    let request = try #require(await transport.lastRequest())
    #expect(request.url?.path == "/api/sync/artwork/\(sha)")
    #expect(request.value(forHTTPHeaderField: "Cache-Control") == nil)
    #expect(!request.allowsExpensiveNetworkAccess)
    #expect(request.timeoutInterval == 20)
    await #expect(throws: FestivalAPIError.invalidResource) {
        try await client.syncArtwork(
            sha256: "not-a-sha", raw: "cover.png", allowsCellular: false
        )
    }
}

@Test func syncAPIClassifiesBusyPortalAndMissingWithoutDroppingMetadata() async throws {
    for (status, retryAfter) in [(429, "27"), (503, "45")] {
        let transport = SyncRecordingTransport(
            status: status, data: Data(), headers: ["Retry-After": retryAfter]
        )
        let client = try FestivalAPI(transport: transport)
        do {
            _ = try await client.syncManifest(
                appVersion: "2612.13.01", cursor: nil, etag: nil,
                allowsCellular: false
            )
            Issue.record("Expected ArtworkHTTPError for \(status)")
        } catch let error as ArtworkHTTPError {
            #expect(error.status == status)
            #expect(error.retryAfter == retryAfter)
        }
    }

    let portal = try FestivalAPI(transport: SyncRecordingTransport(
        status: 200, data: Data("<html>sign in</html>".utf8),
        headers: ["Content-Type": "text/html"]
    ))
    await #expect(throws: FestivalAPIError.captivePortalOrUnreachable) {
        try await portal.syncManifest(
            appVersion: "2612.13.01", cursor: nil, etag: nil,
            allowsCellular: false
        )
    }

    let missing = try FestivalAPI(transport: SyncRecordingTransport(
        status: 404, data: Data()
    ))
    await #expect(throws: FestivalAPIError.httpStatus(404)) {
        try await missing.syncManifest(
            appVersion: "2612.13.01", cursor: nil, etag: nil,
            allowsCellular: false
        )
    }
}

@Test func syncArtworkRejectsTruncatedContentLengthBeforeSHAValidation() async throws {
    let png = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    let sha = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
    let client = try FestivalAPI(transport: SyncRecordingTransport(
        status: 200, data: png,
        headers: ["Content-Type": "image/png", "Content-Length": "\(png.count + 7)"]
    ))
    await #expect(throws: FestivalAPIError.invalidArtwork) {
        try await client.syncArtwork(
            sha256: sha, raw: "cover.png", allowsCellular: false
        )
    }
}

@Test func songsSyncManifestUsesSongsPolicyAndDomainSelection() async throws {
    let wire = Data("""
    {
      "syncVersion": 1,
      "appVersion": "2612.13.01",
      "cursor": "s1.e30",
      "domains": {
        "songs": {
          "schemaVersion": 1,
          "status": "unavailable",
          "position": null,
          "publicationId": null,
          "currentSeason": null,
          "totalCount": 0,
          "manifestDigest": "",
          "reset": false,
          "items": [],
          "removed": []
        }
      }
    }
    """.utf8)
    let transport = SyncRecordingTransport(
        status: 200, data: wire,
        headers: [
            "Content-Type": "application/json; charset=utf-8",
            "Content-Length": "999",
            "Content-Encoding": "br",
            "ETag": "\"songs\"",
        ]
    )
    let client = try FestivalAPI(transport: transport)
    let result = try await client.syncManifest(
        appVersion: "2612.13.01", cursor: nil, etag: "\"old\"",
        domains: ["songs"], policy: .songs
    )
    guard case let .changed(manifest, etag, raw) = result else {
        Issue.record("Expected changed manifest")
        return
    }
    #expect(manifest.domains.songs?.status == .unavailable)
    #expect(etag == "\"songs\"")
    #expect(raw == wire)
    let request = try #require(await transport.lastRequest())
    #expect(request.url?.query?.contains("domains=songs") == true)
    #expect(request.allowsExpensiveNetworkAccess)
    #expect(request.allowsConstrainedNetworkAccess)
    #expect(request.timeoutInterval == 20)
}

@Test func syncContentLengthUsesParameterizedBounds() {
    let compressed = HTTPResult(
        status: 200,
        data: Data(repeating: 1, count: 11),
        headers: ["Content-Length": "3", "Content-Encoding": "gzip"]
    )
    let plain = HTTPResult(
        status: 200,
        data: Data(repeating: 1, count: 11),
        headers: ["Content-Length": "11"]
    )

    #expect(FestivalAPI.matchesExpectedContentLength(compressed, maxBytes: 10))
    #expect(!FestivalAPI.matchesExpectedContentLength(plain, maxBytes: 10))
}
