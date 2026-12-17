import Foundation

/// Machine-readable recovery actions returned by service error payloads.
///
/// The service emits keys and action types only; each app release decides what
/// user-facing copy and UI flow to display.
public enum ServiceErrorAction: String, Codable, Equatable, Sendable {
    case showUnexpectedError = "show_unexpected_error"
    case updateApp = "update_app"
}

/// Structured, key-based error body returned by callable service APIs.
public struct ServiceActionError: Decodable, Equatable, Sendable {
    public let errorCode: Int
    public let errorKey: String
    public let action: ServiceErrorAction
    public let minAppVersion: String?

    public init(
        errorCode: Int,
        errorKey: String,
        action: ServiceErrorAction,
        minAppVersion: String? = nil
    ) {
        self.errorCode = errorCode
        self.errorKey = errorKey
        self.action = action
        self.minAppVersion = minAppVersion
    }

    /// Decode and validate a structured action-error payload from an HTTP error body.
    ///
    /// Returns `nil` for legacy or non-action error payloads so existing HTTP status
    /// classification continues unchanged.
    ///
    /// - Parameter data: Raw HTTP response bytes.
    /// - Returns: A validated `ServiceActionError`, or `nil` when the body does not match.
    public static func decode(from data: Data) -> ServiceActionError? {
        guard !data.isEmpty, data.count <= 16_384,
              let decoded = try? JSONDecoder().decode(ServiceActionError.self, from: data),
              decoded.errorCode > 0,
              !decoded.errorKey.isEmpty,
              decoded.errorKey.utf8.count <= 128 else {
            return nil
        }
        if let minAppVersion = decoded.minAppVersion,
           !FestivalAPI.isValidAppVersion(minAppVersion) {
            return nil
        }
        return decoded
    }
}

extension FestivalAPI {
    /// Query parameter name carrying the optional dotted client version.
    public static let appVersionQueryParameter = "appVersion"

    /// Default client version resolved from `Bundle.main`, or `nil` when running in
    /// a test harness without a dotted marketing version.
    public nonisolated static var defaultAppVersion: String? {
        resolvedAppVersion(from: Bundle.main.infoDictionary)
    }

    /// Extract a validated dotted numeric client version from an Info.plist dictionary.
    ///
    /// - Parameter info: Bundle `infoDictionary`.
    /// - Returns: Valid dotted version string, or `nil` when absent or malformed.
    public nonisolated static func resolvedAppVersion(
        from info: [String: Any]?
    ) -> String? {
        guard let raw = (info?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              isValidAppVersion(raw) else {
            return nil
        }
        return raw
    }

    /// Append the optional `appVersion` query parameter to an API URL when configured.
    ///
    /// Preserves existing query parameters and percent-encoding (including `%2B` for `+`).
    ///
    /// - Parameter url: Target endpoint URL.
    /// - Returns: URL augmented with `appVersion` when `appVersion` is set and absent.
    nonisolated func versionedURL(_ url: URL) -> URL {
        guard let appVersion else { return url }
        guard var components = URLComponents(
            url: url, resolvingAgainstBaseURL: false
        ) else {
            return url
        }
        let existing = components.queryItems ?? []
        if existing.contains(where: {
            $0.name.caseInsensitiveCompare(Self.appVersionQueryParameter) == .orderedSame
        }) {
            return url
        }
        let pair = "\(Self.appVersionQueryParameter)=\(appVersion)"
        if let encoded = components.percentEncodedQuery, !encoded.isEmpty {
            components.percentEncodedQuery = "\(encoded)&\(pair)"
        } else {
            components.percentEncodedQuery = pair
        }
        return components.url ?? url
    }
}
