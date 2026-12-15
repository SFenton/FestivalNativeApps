import Foundation

extension URLError {
    /// Whether this failure means the device could not reach the service at all.
    ///
    /// Cancellation, TLS and malformed-response errors are not offline states.
    var isOffline: Bool {
        switch code {
        case .notConnectedToInternet, .networkConnectionLost,
             .cannotFindHost, .cannotConnectToHost, .timedOut:
            true
        default:
            false
        }
    }
}
