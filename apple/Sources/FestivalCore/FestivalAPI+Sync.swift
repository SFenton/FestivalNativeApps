import CryptoKit
import Foundation

/// A successful or ETag-unchanged public sync read.
public enum SyncManifestResult: Sendable {
    case changed(SyncManifest, etag: String?)
    case notModified
}

/// Keyless, validated public sync-mirror reads.
extension FestivalAPI {
    /// Read the version-routed `/api/sync` domain envelope.
    ///
    /// - Parameters:
    ///   - appVersion: Valid dotted app version.
    ///   - cursor: Opaque previously returned cursor.
    ///   - etag: Previous strong entity tag.
    ///   - allowsCellular: User's `Sync on Cellular` preference.
    /// - Returns: Decoded sync manifest or `.notModified`.
    /// - Throws: Validation, HTTP, transport or unsupported-wire errors.
    public func syncManifest(
        appVersion: String, cursor: String?, etag: String?,
        allowsCellular: Bool
    ) async throws -> SyncManifestResult {
        guard Self.isValidAppVersion(appVersion) else {
            throw FestivalAPIError.invalidResource
        }
        var components = URLComponents(
            url: baseURL.appendingPathComponent("api").appendingPathComponent("sync"),
            resolvingAgainstBaseURL: false
        )
        var query = [URLQueryItem(name: "appVersion", value: appVersion)]
        if let cursor, cursor.hasPrefix("s1."), cursor.utf8.count <= 4_096 {
            query.append(URLQueryItem(name: "cursor", value: cursor))
        }
        components?.queryItems = query
        guard let url = components?.url else { throw FestivalAPIError.invalidResource }
        var request = Self.makeRequest(url)
        let timeouts = Self.syncTimeouts(manifest: true)
        request.timeoutInterval = timeouts.idle
        request.allowsExpensiveNetworkAccess = allowsCellular
        request.allowsConstrainedNetworkAccess = false
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let response: HTTPResult
        do {
            response = try await sendWithWallTimeout(request, timeout: timeouts.wall)
        } catch let error as URLError
            where error.networkUnavailableReason == .expensive
            || error.networkUnavailableReason == .constrained {
            throw FestivalAPIError.artworkNetworkBlocked
        }
        if response.status == 304 { return .notModified }
        if response.status == 429 || response.status == 503 {
            throw ArtworkHTTPError(
                status: response.status, retryAfter: response.header("Retry-After")
            )
        }
        guard response.status == 200 else {
            throw FestivalAPIError.httpStatus(response.status)
        }
        guard response.header("Content-Type")?.lowercased()
            .hasPrefix("application/json") == true else {
            throw FestivalAPIError.captivePortalOrUnreachable
        }
        guard response.data.count <= 8_388_608,
              Self.matchesExpectedContentLength(response) else {
            throw FestivalAPIError.invalidResponse
        }
        do {
            let manifest = try JSONDecoder().decode(SyncManifest.self, from: response.data)
            try manifest.validate(expectedAppVersion: appVersion)
            return .changed(manifest, etag: response.header("ETag"))
        } catch FestivalAPIError.invalidArtwork {
            throw FestivalAPIError.invalidResponse
        } catch FestivalAPIError.invalidResponse {
            throw FestivalAPIError.invalidResponse
        } catch {
            throw FestivalAPIError.invalidResponse
        }
    }

    /// Build and fetch one immutable SHA-addressed mirror object.
    ///
    /// - Parameters:
    ///   - sha256: Validated lowercase SHA-256.
    ///   - raw: Original artwork path retained for disk metadata.
    ///   - allowsCellular: User's `Sync on Cellular` preference.
    /// - Returns: Verified bytes and response content type.
    /// - Throws: Invalid SHA, HTTP, transport or wire-byte errors.
    public func syncArtwork(
        sha256: String, raw: String, allowsCellular: Bool
    ) async throws -> (data: Data, contentType: String) {
        guard SyncArtworkItem.isValidSHA256(sha256) else {
            throw FestivalAPIError.invalidResource
        }
        let url = baseURL
            .appendingPathComponent("api")
            .appendingPathComponent("sync")
            .appendingPathComponent("artwork")
            .appendingPathComponent(sha256)
        var request = Self.makeRequest(url)
        let timeouts = Self.syncTimeouts(manifest: false)
        request.timeoutInterval = timeouts.idle
        request.setValue(nil, forHTTPHeaderField: "Cache-Control")
        request.allowsExpensiveNetworkAccess = allowsCellular
        request.allowsConstrainedNetworkAccess = false
        let response: HTTPResult
        do {
            response = try await sendWithWallTimeout(request, timeout: timeouts.wall)
        } catch let error as URLError
            where error.networkUnavailableReason == .expensive
            || error.networkUnavailableReason == .constrained {
            throw FestivalAPIError.artworkNetworkBlocked
        }
        if response.status == 429 || response.status == 503 {
            throw ArtworkHTTPError(
                status: response.status, retryAfter: response.header("Retry-After")
            )
        }
        guard response.status == 200 else {
            throw FestivalAPIError.httpStatus(response.status)
        }
        if response.header("Content-Type")?.lowercased().hasPrefix("text/html") == true {
            throw FestivalAPIError.captivePortalOrUnreachable
        }
        guard !response.data.isEmpty, response.data.count <= 8_388_608,
              Self.matchesExpectedContentLength(response),
              let contentType = response.header("Content-Type"),
              ["image/png", "image/jpeg", "image/webp"].contains(contentType.lowercased()),
              ArtworkPayloadDigest.sha256(response.data) == sha256 else {
            throw FestivalAPIError.invalidArtwork
        }
        _ = raw
        return (response.data, contentType)
    }

    /// Build a validated immutable object URL for the shared artwork cache path.
    public func syncArtworkURL(sha256: String) throws -> URL {
        guard SyncArtworkItem.isValidSHA256(sha256) else {
            throw FestivalAPIError.invalidResource
        }
        return baseURL
            .appendingPathComponent("api")
            .appendingPathComponent("sync")
            .appendingPathComponent("artwork")
            .appendingPathComponent(sha256)
    }

    static func isValidAppVersion(_ value: String) -> Bool {
        guard value.utf8.count <= 32 else { return false }
        let components = value.split(separator: ".", omittingEmptySubsequences: false)
        return (1...4).contains(components.count)
            && components.allSatisfy {
                (1...9).contains($0.utf8.count)
                    && $0.utf8.allSatisfy { (48...57).contains($0) }
            }
    }

    static func syncTimeouts(
        manifest: Bool
    ) -> (idle: TimeInterval, wall: TimeInterval) {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["FST_DEBUG_SYNC_TIMEOUT_MS"],
           let milliseconds = Double(raw), milliseconds > 0 {
            let seconds = milliseconds / 1_000
            return (seconds, seconds)
        }
        #endif
        return manifest ? (15, 20) : (20, 45)
    }

    static func matchesExpectedContentLength(_ response: HTTPResult) -> Bool {
        guard let raw = response.header("Content-Length") else { return true }
        guard let expected = Int64(raw), expected >= 0, expected <= 8_388_608 else {
            return false
        }
        return expected == Int64(response.data.count)
    }

    func sendWithWallTimeout(
        _ request: URLRequest, timeout: TimeInterval
    ) async throws -> HTTPResult {
        try await withThrowingTaskGroup(of: HTTPResult.self) { group in
            group.addTask { try await self.send(request) }
            group.addTask {
                try await Task.sleep(for: .seconds(timeout))
                throw URLError(.timedOut)
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }
}

private enum ArtworkPayloadDigest {
    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
