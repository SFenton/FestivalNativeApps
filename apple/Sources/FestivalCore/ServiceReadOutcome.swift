import Foundation

// MARK: - Service read outcome

/// The transport-independent result class for a public service read.
///
/// Presentation chooses native loading, empty, syncing and failure controls from this
/// classifier; endpoint-specific content models remain responsible for decoding.
public enum ServiceReadOutcome: Equatable, Sendable {
    /// A successfully decoded response with usable content.
    case content
    /// A successful response whose body explicitly represents no rows.
    case empty
    /// An accepted HTTP 202 response whose data is still being prepared.
    case syncing
    /// A short score-publication freeze. A retained same-publication body may satisfy it.
    case transientFreeze
    /// The device could not reach the service.
    case offline
    /// The requested resource does not exist.
    case notFound
    /// Any other HTTP, decoding, transport or service failure.
    case failed

    /// Classify a raw response without deciding whether its endpoint-specific model is empty.
    ///
    /// - Parameter response: Raw status, headers and bytes.
    /// - Returns: The transport-level outcome.
    public static func classify(_ response: HTTPResult) -> ServiceReadOutcome {
        switch response.status {
        case 202:
            return .syncing
        case 200...299 where response.data.isEmpty:
            return .empty
        case 200...299:
            return .content
        case 404:
            return .notFound
        case 503 where response.header(ServiceFreezeReason.header).map(
            ServiceFreezeReason.isScoreUpdate
        ) == true:
            return .transientFreeze
        default:
            return .failed
        }
    }

    /// Classify an error thrown by the transport or shared client.
    ///
    /// - Parameter error: Any service or transport failure.
    /// - Returns: The user-facing outcome class.
    public static func classify(_ error: any Error) -> ServiceReadOutcome {
        switch error {
        case let error as FestivalAPIError:
            switch error {
            case .syncing:
                return .syncing
            case .httpStatus(404):
                return .notFound
            case let .publicReadFrozen(reason, _)
                where ServiceFreezeReason.isScoreUpdate(reason):
                return .transientFreeze
            default:
                return .failed
            }
        case let error as URLError where error.isOffline:
            return .offline
        default:
            return .failed
        }
    }

    /// Whether a response can be recovered by one immediate sub-second retry.
    ///
    /// Only the commit/publish boundary is short enough for this policy. Long scrapes
    /// remain visible `scrapeInProgress` states with their normal retry scheduler.
    ///
    /// - Parameter response: Raw service response.
    /// - Returns: `true` for publication commit/publish 503s and publication conflicts.
    static func isFastRetryable(_ response: HTTPResult) -> Bool {
        if response.status == 409,
           (try? JSONDecoder().decode(FastRetryConflict.self, from: response.data))?.status
                == "publication_changed" {
            return true
        }
        guard response.status == 503,
              let reason = response.header(ServiceFreezeReason.header)?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return ["publication-commit", "publication-commit-deferred", "publish"].contains(reason)
    }
}

/// Minimal conflict body shared by the fast-retry classifier.
private struct FastRetryConflict: Decodable {
    let status: String
}
