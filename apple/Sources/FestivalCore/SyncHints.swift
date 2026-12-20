import Foundation

/// One validated idempotent full-state hint from `/api/sync/ws`.
public struct SyncHint: Equatable, Sendable {
    public let seq: UInt64
    public let publicationId: Int?
    public let positions: [String: SyncPosition]
    public let spreadMs: Int
    public let isHello: Bool
    public let version: Int
    public let changed: Set<String>

    public init(
        seq: UInt64, publicationId: Int?, positions: [String: SyncPosition],
        spreadMs: Int, isHello: Bool, version: Int = 1, changed: Set<String> = []
    ) {
        self.seq = seq
        self.publicationId = publicationId
        self.positions = positions
        self.spreadMs = min(30_000, max(0, spreadMs))
        self.isHello = isHello
        self.version = version
        self.changed = changed
    }

    private static let knownV2OfflineDomains: Set<String> = [
        "offline-meta",
        "offline-dir",
        "offline-boards",
        "offline-bandboards",
        "offline-rankings",
        "offline-profiles",
        "offline-subjects",
    ]

    /// Decode and validate one server text/binary hint frame.
    ///
    /// - Parameter data: At most 64 KB of UTF-8 JSON.
    /// - Returns: A sync hint, or `nil` for unsupported/malformed frames.
    public static func parse(_ data: Data) -> SyncHint? {
        guard data.count <= URLSessionSyncHintSocket.maximumMessageSize,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String,
              type == "sync_hello" || type == "sync_changed",
              let v = object["v"] as? NSNumber, [1, 2].contains(v.intValue),
              let sequence = object["seq"] as? NSNumber,
              sequence.int64Value >= 0,
              Double(sequence.uint64Value) == sequence.doubleValue,
              let domains = object["domains"] as? [String: Any] else {
            return nil
        }
        let publicationId = (object["publicationId"] as? NSNumber).flatMap {
            number -> Int? in
            let value = number.intValue
            return value > 0 && Double(value) == number.doubleValue ? value : nil
        }
        var positions: [String: SyncPosition] = [:]
        for (domain, rawValue) in domains {
            let known = domain == "artwork" || domain == "songs"
                || (v.intValue == 2 && Self.knownV2OfflineDomains.contains(domain))
            if !known {
                if v.intValue == 1 { return nil }
                continue
            }
            guard let raw = rawValue as? String,
                  let position = try? SyncPosition(rawValue: raw) else {
                return nil
            }
            if v.intValue == 2, domain.hasPrefix("offline-"),
               !position.epoch.hasPrefix(domain == "offline-subjects" ? "s" : "e") { return nil }
            positions[domain] = position
        }
        let spread = (object["spreadMs"] as? NSNumber)?.intValue ?? 0
        return SyncHint(
            seq: sequence.uint64Value,
            publicationId: publicationId,
            positions: positions,
            spreadMs: min(30_000, max(0, spread)),
            isHello: type == "sync_hello", version: v.intValue,
            changed: Set(((object["changed"] as? [Any]) ?? []).compactMap { $0 as? String })
        )
    }
}

/// Events surfaced by the operational sync socket.
public enum SyncHintSocketEvent: Equatable, Sendable {
    case opened
    case hint(SyncHint)
    case unsupported
}

/// A temporary HTTP rejection of the WebSocket upgrade.
public struct SyncHintSocketHTTPError: Error, Equatable, Sendable {
    public let status: Int
    public let retryAfter: TimeInterval?

    public init(status: Int, retryAfter: TimeInterval?) {
        self.status = status
        self.retryAfter = retryAfter
    }
}

/// Receive-only sync hint connection, injectable for loopback and hosted tests.
public protocol SyncHintSocket: Sendable {
    /// Connect to one validated sync socket URL.
    ///
    /// - Parameter url: Public `wss://…/api/sync/ws?v=1`.
    /// - Returns: A stream that finishes or throws when the socket ends.
    func connect(to url: URL) -> AsyncThrowingStream<SyncHintSocketEvent, any Error>
}

extension FestivalAPI {
    /// Build the anonymous receive-only operational sync hint URL.
    public nonisolated func syncHintsURL(version: Int = 1) throws -> URL {
        guard [1, 2].contains(version) else { throw FestivalAPIError.invalidResource }
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("api").appendingPathComponent("sync/ws"),
            resolvingAgainstBaseURL: false
        ) else {
            throw FestivalAPIError.invalidResource
        }
        switch components.scheme {
        case "https":
            components.scheme = "wss"
        case "http" where usesLoopbackOrigin:
            components.scheme = "ws"
        default:
            throw FestivalAPIError.invalidResource
        }
        components.queryItems = [URLQueryItem(name: "v", value: String(version))]
        guard let url = components.url else { throw FestivalAPIError.invalidResource }
        return url
    }
}

/// Ephemeral, cache-free `URLSessionWebSocketTask` that only receives hint frames.
public struct URLSessionSyncHintSocket: SyncHintSocket {
    public static let maximumMessageSize = 64 << 10

    public init() {}

    public func connect(
        to url: URL
    ) -> AsyncThrowingStream<SyncHintSocketEvent, any Error> {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        let delegate = SyncHintHandshakeDelegate()
        let session = URLSession(
            configuration: configuration,
            delegate: delegate,
            delegateQueue: nil
        )
        var request = URLRequest(
            url: url, cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 30
        )
        request.allowsExpensiveNetworkAccess = true
        request.allowsConstrainedNetworkAccess = true
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = Self.maximumMessageSize
        return AsyncThrowingStream { continuation in
            let reader = Task {
                task.resume()
                var opened = false
                do {
                    while !Task.isCancelled {
                        let message = try await task.receive()
                        if !opened {
                            opened = true
                            continuation.yield(.opened)
                        }
                        let data: Data
                        switch message {
                        case let .string(text):
                            data = Data(text.utf8)
                        case let .data(bytes):
                            data = bytes
                        @unknown default:
                            continue
                        }
                        guard data.count <= Self.maximumMessageSize else {
                            throw FestivalAPIError.invalidResponse
                        }
                        if let hint = SyncHint.parse(data) {
                            continuation.yield(.hint(hint))
                        }
                    }
                    continuation.finish()
                } catch {
                    let response = (task.response as? HTTPURLResponse)
                        ?? delegate.httpResponse
                    switch Self.classifyFailure(
                        error: error, response: response, opened: opened,
                        closeCode: task.closeCode
                    ) {
                    case .unsupported:
                        if !opened {
                            continuation.yield(.unsupported)
                        }
                        continuation.finish()
                    case let .busy(httpError):
                        continuation.finish(throwing: httpError)
                    case .closed:
                        continuation.finish()
                    case let .transport(transportError):
                        continuation.finish(throwing: transportError)
                    }
                }
            }
            continuation.onTermination = { _ in
                reader.cancel()
                task.cancel(with: .goingAway, reason: nil)
                session.invalidateAndCancel()
            }
        }
    }

    /// Classify a WebSocket handshake or receive failure using HTTP status and `Retry-After`.
    public enum FailureDisposition {
        case unsupported
        case busy(SyncHintSocketHTTPError)
        case closed
        case transport(any Error)
    }

    public static func classifyFailure(
        error: any Error,
        response: HTTPURLResponse?,
        opened: Bool = false,
        closeCode: URLSessionWebSocketTask.CloseCode = .invalid,
        now: Date = .now
    ) -> FailureDisposition {
        let code = response?.statusCode ?? status(from: error)
        if let code, [400, 404, 426].contains(code) {
            return .unsupported
        }
        if let code, [429, 503].contains(code) {
            let header = response?.value(forHTTPHeaderField: "Retry-After")
            let retryAfter = TimeInterval(RetryAfter.seconds(header, now: now))
            return .busy(SyncHintSocketHTTPError(
                status: code, retryAfter: retryAfter
            ))
        }
        if opened, closeCode != .invalid {
            return .closed
        }
        return .transport(error)
    }

    private static func status(from error: any Error) -> Int? {
        let info = (error as NSError).userInfo
        let candidates = [
            info["_kCFStreamErrorHTTPResponseStatusCode"] as? Int,
            info["NSURLErrorFailingURLResponseStatusCode"] as? Int,
            info["HTTPStatusCode"] as? Int,
        ].compactMap { $0 }
        return candidates.first
    }
}

private final class SyncHintHandshakeDelegate: NSObject, URLSessionTaskDelegate,
    @unchecked Sendable {
    private let lock = NSLock()
    private var capturedResponse: HTTPURLResponse?

    var httpResponse: HTTPURLResponse? {
        lock.withLock { capturedResponse }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        if let response = task.response as? HTTPURLResponse {
            lock.withLock { capturedResponse = response }
        }
    }
}
