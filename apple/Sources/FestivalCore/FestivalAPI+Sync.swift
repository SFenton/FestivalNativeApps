import CryptoKit
import Foundation

/// A successful or ETag-unchanged public sync read.
public enum SyncManifestResult: Sendable {
    case changed(SyncManifest, etag: String?, rawData: Data)
    case notModified
}

public enum SyncSubjectsResult: Sendable {
    case changed(SyncSubjectsResponse, etag: String?, rawData: Data)
    case notModified
}

/// Network and response bounds for one public sync-manifest read.
public enum SyncRequestPolicy: Sendable, Equatable {
    case songs
    case shop
    case artwork(allowsCellular: Bool)
    case offlineManifest
    case offlineBlob(allowsCellular: Bool, allowsConstrained: Bool)

    public var allowsExpensive: Bool {
        switch self {
        case .songs, .shop: true
        case let .artwork(allowsCellular): allowsCellular
        case .offlineManifest: true
        case let .offlineBlob(allowsCellular, _): allowsCellular
        }
    }

    public var allowsConstrained: Bool {
        switch self {
        case .songs, .shop: true
        case .artwork: false
        case .offlineManifest: true
        case let .offlineBlob(_, allowsConstrained): allowsConstrained
        }
    }

    public var requestTimeout: TimeInterval {
        switch self {
        case .songs, .shop: 20
        case .artwork: 15
        case .offlineManifest: 15
        case .offlineBlob: 20
        }
    }

    public var resourceTimeout: TimeInterval {
        switch self {
        case .songs, .shop: 60
        case .artwork: 20
        case .offlineManifest: 30
        case .offlineBlob: 60
        }
    }

    public var maxBytes: Int {
        switch self {
        case .songs: 16 << 20
        case .shop: 4 << 20
        case .artwork: 8_388_608
        case .offlineManifest, .offlineBlob: 4_194_304
        }
    }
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
        try await syncManifest(
            appVersion: appVersion, cursor: cursor, etag: etag,
            domains: ["artwork"], policy: .artwork(allowsCellular: allowsCellular)
        )
    }

    /// Read an explicit set of version-routed public sync domains.
    ///
    /// - Parameters:
    ///   - appVersion: Valid dotted app version.
    ///   - cursor: Opaque previously returned cursor.
    ///   - etag: Previous strong entity tag.
    ///   - domains: One or more registered domain identifiers.
    ///   - policy: Network and response limits for this read.
    /// - Returns: Decoded manifest plus original bytes, or `.notModified`.
    public func syncManifest(
        appVersion: String, cursor: String?, etag: String?,
        domains: [String], policy: SyncRequestPolicy
    ) async throws -> SyncManifestResult {
        guard Self.isValidAppVersion(appVersion) else {
            throw FestivalAPIError.invalidResource
        }
        guard (1...16).contains(domains.count), domains.sorted().joined(separator: ",").utf8.count <= 384,
              domains.allSatisfy(Self.isValidSyncDomain),
              Set(domains).count == domains.count else {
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
        query.append(URLQueryItem(
            name: "domains", value: domains.sorted().joined(separator: ",")
        ))
        components?.queryItems = query
        guard let url = components?.url else { throw FestivalAPIError.invalidResource }
        var request = Self.makeRequest(url)
        let timeouts = Self.syncTimeouts(policy: policy)
        request.timeoutInterval = timeouts.idle
        request.allowsExpensiveNetworkAccess = policy.allowsExpensive
        request.allowsConstrainedNetworkAccess = policy.allowsConstrained
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let response: HTTPResult
        do {
            response = try await sendWithWallTimeout(
                request, timeout: timeouts.wall
            )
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
        if let actionError = ServiceActionError.decode(from: response.data),
           !(200...299).contains(response.status) {
            throw FestivalAPIError.actionRequired(actionError, httpStatus: response.status)
        }
        guard response.status == 200 else {
            throw FestivalAPIError.httpStatus(response.status)
        }
        guard response.header("Content-Type")?.lowercased()
            .hasPrefix("application/json") == true else {
            throw FestivalAPIError.captivePortalOrUnreachable
        }
        guard response.data.count <= policy.maxBytes,
              Self.matchesExpectedContentLength(response, maxBytes: policy.maxBytes) else {
            throw FestivalAPIError.invalidResponse
        }
        do {
            let manifest = try JSONDecoder().decode(SyncManifest.self, from: response.data)
            try manifest.validate(expectedAppVersion: appVersion)
            return .changed(
                manifest, etag: response.header("ETag"), rawData: response.data
            )
        } catch FestivalAPIError.invalidArtwork {
            throw FestivalAPIError.invalidResponse
        } catch FestivalAPIError.invalidResponse {
            throw FestivalAPIError.invalidResponse
        } catch {
            throw FestivalAPIError.invalidResponse
        }
    }

    /// Read 1–8 explicitly selected public subject manifests without selected-profile headers.
    public func syncSubjects(appVersion: String, subjects: [String], cursor: String?, etag: String?,
                             policy: SyncRequestPolicy = .offlineManifest) async throws -> SyncSubjectsResult {
        let unique = Set(subjects)
        guard Self.isValidAppVersion(appVersion), (1...8).contains(unique.count),
              unique.allSatisfy(OfflineSyncCursor.validSubject) else { throw FestivalAPIError.invalidResource }
        var components = URLComponents(url: baseURL.appendingPathComponent("api/sync/subjects"), resolvingAgainstBaseURL: false)
        var query = [URLQueryItem(name: "appVersion", value: appVersion), URLQueryItem(name: "s", value: unique.sorted().joined(separator: ","))]
        if let cursor, cursor.hasPrefix("s1."), cursor.utf8.count <= 4096 { query.append(.init(name: "cursor", value: cursor)) }
        components?.queryItems = query
        guard let url = components?.url else { throw FestivalAPIError.invalidResource }
        var request = Self.makeRequest(url)
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let timeouts = Self.syncTimeouts(policy: policy)
        request.timeoutInterval = timeouts.idle
        request.allowsExpensiveNetworkAccess = policy.allowsExpensive
        request.allowsConstrainedNetworkAccess = policy.allowsConstrained
        let response = try await sendWithWallTimeout(request, timeout: timeouts.wall)
        if response.status == 304 { return .notModified }
        if response.status == 429 || response.status == 503 { throw ArtworkHTTPError(status: response.status, retryAfter: response.header("Retry-After")) }
        if let action = ServiceActionError.decode(from: response.data), !(200...299).contains(response.status) { throw FestivalAPIError.actionRequired(action, httpStatus: response.status) }
        guard response.status == 200, response.header("Content-Type")?.lowercased().hasPrefix("application/json") == true,
              response.data.count <= policy.maxBytes else { throw FestivalAPIError.invalidResponse }
        do {
            let manifest = try JSONDecoder().decode(SyncSubjectsResponse.self, from: response.data)
            try manifest.validate(expectedAppVersion: appVersion)
            return .changed(manifest, etag: response.header("ETag"), rawData: response.data)
        } catch { throw FestivalAPIError.invalidResponse }
    }

    /// Fetch immutable gzip bytes and verify integrity before zlib.
    public func syncOfflineShard(sha256: String, wireBytes: Int, rawBytes: Int,
                                 policy: SyncRequestPolicy) async throws -> Data {
        guard SyncArtworkItem.isValidSHA256(sha256), (1...4_194_304).contains(wireBytes),
              (0...16_777_216).contains(rawBytes) else { throw FestivalAPIError.invalidResource }
        let url = baseURL.appendingPathComponent("api/sync/offline/v1/\(sha256)")
        var request = Self.makeRequest(url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let timeouts = Self.syncTimeouts(policy: policy)
        request.timeoutInterval = timeouts.idle
        request.allowsExpensiveNetworkAccess = policy.allowsExpensive
        request.allowsConstrainedNetworkAccess = policy.allowsConstrained
        let response = try await sendWithWallTimeout(request, timeout: timeouts.wall, using: bulkTransport)
        if response.status == 429 || response.status == 503 { throw ArtworkHTTPError(status: response.status, retryAfter: response.header("Retry-After")) }
        if let action = ServiceActionError.decode(from: response.data), !(200...299).contains(response.status) { throw FestivalAPIError.actionRequired(action, httpStatus: response.status) }
        guard response.status == 200, response.header("Content-Type") == "application/vnd.fst.offline+gzip",
              response.header("Content-Encoding").map({ $0.isEmpty || $0.lowercased() == "identity" }) ?? true,
              response.header("Content-Length").map({ Int($0) == wireBytes }) ?? true else { throw FestivalAPIError.invalidResponse }
        try OfflineShardCodec.verifyWire(response.data, sha256: sha256, wireBytes: wireBytes)
        return response.data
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
            response = try await sendWithWallTimeout(
                request, timeout: timeouts.wall, using: bulkTransport
            )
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
              Self.matchesExpectedContentLength(response, maxBytes: 8_388_608),
              let contentType = response.header("Content-Type"),
              ["image/png", "image/jpeg", "image/webp"].contains(contentType.lowercased()),
              ArtworkPayloadDigest.sha256(response.data) == sha256 else {
            throw FestivalAPIError.invalidArtwork
        }
        _ = raw
        return (response.data, contentType)
    }

    /// Build a validated immutable object URL for the shared artwork cache path.
    public nonisolated func syncArtworkURL(sha256: String) throws -> URL {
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
        policy: SyncRequestPolicy
    ) -> (idle: TimeInterval, wall: TimeInterval) {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["FST_DEBUG_SYNC_TIMEOUT_MS"],
           let milliseconds = Double(raw), milliseconds > 0 {
            let seconds = milliseconds / 1_000
            return (seconds, seconds)
        }
        #endif
        return (policy.requestTimeout, policy.resourceTimeout)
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

    static func isValidSyncDomain(_ value: String) -> Bool {
        guard (1...32).contains(value.utf8.count) else { return false }
        return value.utf8.enumerated().allSatisfy { index, byte in
            if index == 0 { return (97...122).contains(byte) }
            return (97...122).contains(byte)
                || (48...57).contains(byte)
                || byte == 45
        }
    }

    static func matchesExpectedContentLength(
        _ response: HTTPResult, maxBytes: Int = 8_388_608
    ) -> Bool {
        if let encoding = response.header("Content-Encoding"), !encoding.isEmpty {
            return true
        }
        guard let raw = response.header("Content-Length") else { return true }
        guard maxBytes >= 0,
              let expected = Int64(raw), expected >= 0, expected <= Int64(maxBytes) else {
            return false
        }
        return expected == Int64(response.data.count)
    }

    func sendWithWallTimeout(
        _ request: URLRequest, timeout: TimeInterval,
        using selectedTransport: (any HTTPTransport)? = nil
    ) async throws -> HTTPResult {
        let selectedTransport = selectedTransport ?? transport
        return try await withThrowingTaskGroup(of: HTTPResult.self) { group in
            group.addTask {
                try Self.validateKeyless(request)
                try Task.checkCancellation()
                let response = try await selectedTransport.send(request)
                try Task.checkCancellation()
                return response
            }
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
