import CryptoKit
import Darwin
import Foundation
import Testing
@testable import FestivalCore

// MARK: - MAC.spec R2 sync recovery

@Suite("Mac sync recovery")
struct MacSyncRecoveryTests {
    @Test("partial hints are validated as a whole, including numeric and domain boundaries")
    func partialHints() throws {
        let malformed = [
            "not json", "[]", "null",
            #"{"type":"sync_changed","v":1,"seq":0}"#,
            #"{"type":"sync_changed","v":1,"seq":0,"domains":[]}"#,
            #"{"type":"sync_changed","v":1,"seq":0,"domains":{"songs":4}}"#,
            #"{"type":"sync_changed","v":1,"seq":0,"domains":{"songs":"epoch.1","bad":"epoch.2"}}"#,
            #"{"type":"sync_changed","v":1,"seq":0,"domains":{"songs":"epoch.1","artwork":"epoch.bad"}}"#,
            #"{"type":"sync_changed","v":1,"seq":0,"domains":{"songs":"epoch.1.2"}}"#,
            #"{"type":"sync_changed","v":1,"seq":-1,"domains":{}}"#,
            #"{"type":"sync_changed","v":1,"seq":0.5,"domains":{}}"#,
            #"{"type":"sync_changed","v":1,"seq":"1","domains":{}}"#,
            #"{"type":"sync_changed","v":2,"seq":0,"domains":{}}"#,
            #"{"type":"shop_snapshot","v":1,"seq":0,"domains":{}}"#,
        ]
        for frame in malformed {
            #expect(SyncHint.parse(Data(frame.utf8)) == nil, "\(frame)")
        }

        let empty = try #require(SyncHint.parse(Data(#"""
        {"type":"sync_changed","v":1,"seq":0,"publicationId":-1,"domains":{},"spreadMs":-9}
        """#.utf8)))
        #expect(empty.seq == 0)
        #expect(empty.publicationId == nil)
        #expect(empty.positions.isEmpty)
        #expect(empty.spreadMs == 0)
        #expect(!empty.isHello)
        for publicationId in ["0", "1.5", #""9""#] {
            let frame = """
            {"type":"sync_hello","v":1,"seq":1,"publicationId":\(publicationId),"domains":{}}
            """
            #expect(SyncHint.parse(Data(frame.utf8))?.publicationId == nil)
        }

        let valid = #"{"type":"sync_hello","v":1,"seq":9223372036854775807,"publicationId":9,"domains":{"artwork":"epoch.2","songs":"epoch.3"},"spreadMs":30001}"#
        let padded = valid + String(repeating: " ", count: URLSessionSyncHintSocket.maximumMessageSize - valid.utf8.count)
        let hint = try #require(SyncHint.parse(Data(padded.utf8)))
        #expect(hint.seq == UInt64(Int64.max))
        #expect(hint.publicationId == 9)
        #expect(hint.positions["artwork"]?.revision == 2)
        #expect(hint.positions["songs"]?.revision == 3)
        #expect(hint.spreadMs == 30_000)
        #expect(hint.isHello)
        #expect(SyncHint.parse(Data((padded + " ").utf8)) == nil)
    }

    @Test("publication messages distinguish a valid change from malformed or unrelated frames")
    func publicationFrameShapes() {
        let frames = [
            "not json", "[]", "null", #"{"type":"shop_snapshot","publicationId":9}"#,
            #"{"type":"publication_changed_extra","publicationId":9}"#,
            #"{"type":9,"publicationId":9}"#,
        ]
        for frame in frames {
            #expect(PublicationLiveMessage.parse(Data(frame.utf8)) == .other, "\(frame)")
        }
        for publicationId in ["0", "-4", "1.5", #""9""#, "null"] {
            let frame = #"{"type":"publication_changed","publicationId":\#(publicationId)}"#
            #expect(PublicationLiveMessage.parse(Data(frame.utf8)) == .publicationChanged(nil))
        }
        #expect(PublicationLiveMessage.parse(Data(#"{"type":"publication_changed"}"#.utf8))
            == .publicationChanged(nil))
        #expect(PublicationLiveMessage.parse(Data(#"{"type":"publication_changed","publicationId":9}"#.utf8))
            == .publicationChanged(9))
    }

    @Test("hint upgrade failures honor HTTP precedence, close state and bounded Retry-After")
    func hintFailureDisposition() throws {
        let url = try #require(URL(string: "http://127.0.0.1:1234/api/sync/ws?v=1"))
        let transport = URLError(.networkConnectionLost)
        for status in [400, 404, 426] {
            let response = try #require(HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil
            ))
            #expect(recoveryDisposition(
                URLSessionSyncHintSocket.classifyFailure(error: transport, response: response)
            ) == "unsupported")
        }
        let conflicting = NSError(domain: "fixture", code: 1, userInfo: [
            "HTTPStatusCode": 426,
        ])
        let busy = try #require(HTTPURLResponse(
            url: url, statusCode: 503, httpVersion: "HTTP/1.1",
            headerFields: ["Retry-After": "Wed, 09 Nov 1994 11:33:17 GMT"]
        ))
        let retry = try recoveryBusy(URLSessionSyncHintSocket.classifyFailure(
            error: conflicting, response: busy, now: Date(timeIntervalSince1970: 784_380_617)
        ))
        #expect(retry.status == 503)
        #expect(retry.retryAfter == 180)

        for (key, code) in [
            ("_kCFStreamErrorHTTPResponseStatusCode", 429),
            ("NSURLErrorFailingURLResponseStatusCode", 503),
            ("HTTPStatusCode", 404),
        ] {
            let error = NSError(domain: "fixture", code: 1, userInfo: [key: code])
            let result = URLSessionSyncHintSocket.classifyFailure(error: error, response: nil)
            if code == 404 {
                #expect(recoveryDisposition(result) == "unsupported")
            } else {
                let retry = try recoveryBusy(result)
                #expect(retry.status == code)
                #expect(retry.retryAfter == 60)
            }
        }

        for (opened, close, expected) in [
            (false, URLSessionWebSocketTask.CloseCode.normalClosure, "transport"),
            (true, .invalid, "transport"), (true, .normalClosure, "closed"),
            (true, .goingAway, "closed"),
        ] {
            let result = URLSessionSyncHintSocket.classifyFailure(
                error: transport, response: nil, opened: opened, closeCode: close
            )
            #expect(recoveryDisposition(result) == expected)
            if case let .transport(error) = result {
                #expect((error as? URLError)?.code == .networkConnectionLost)
            }
        }
        let conflict = try #require(HTTPURLResponse(
            url: url, statusCode: 409, httpVersion: "HTTP/1.1", headerFields: nil
        ))
        #expect(recoveryDisposition(URLSessionSyncHintSocket.classifyFailure(
            error: transport, response: conflict, opened: true, closeCode: .invalid
        )) == "transport")
    }

    @Test("only HTTPS and loopback HTTP origins produce anonymous websocket URLs")
    func socketURLSafety() throws {
        for origin in ["http://localhost:1234", "http://127.0.0.1:1234", "http://[::1]:1234"] {
            let client = try FestivalAPI(baseURL: #require(URL(string: origin)), transport: MacRecoveryHTTP())
            #expect(try client.syncHintsURL().absoluteString.hasPrefix("ws://"))
            #expect(try client.liveUpdatesURL(publicationId: 7).absoluteString.hasSuffix("/api/ws?publicationId=7"))
            #expect(throws: FestivalAPIError.invalidResource) {
                try client.liveUpdatesURL(publicationId: 0)
            }
        }
        #expect(throws: FestivalAPIError.insecureBaseURL) {
            try FestivalAPI(baseURL: #require(URL(string: "http://example.test")), transport: MacRecoveryHTTP())
        }
        #expect(throws: FestivalAPIError.insecureBaseURL) {
            try FestivalAPI(baseURL: #require(URL(string: "wss://example.test")), transport: MacRecoveryHTTP())
        }
    }

    @Test("the hint socket ignores partial and malformed frames and closes normally after binary data")
    func hintSocketFrames() async throws {
        let valid = MacRecoveryFrame.text(#"""
        {"type":"sync_changed","v":1,"seq":4,"publicationId":8,"domains":{"songs":"epoch.3"}}
        """#)
        let hello = MacRecoveryFrame.binary(Data(#"""
        {"type":"sync_hello","v":1,"seq":3,"domains":{"artwork":"epoch.2"}}
        """#.utf8))
        let fixture = try MacRecoverySocket(scripts: [.upgrade([
            .text("not json"),
            .text(#"{"type":"sync_changed","v":1,"seq":2,"domains":{"songs":"epoch.bad"}}"#),
            .text(#"{"type":"sync_changed","v":1,"seq":2,"domains":{"songs":"epoch.2","unknown":"epoch.3"}}"#),
            .text(#"{"type":"shop_snapshot","v":1,"seq":2,"domains":{}}"#),
            hello, valid, .close,
        ], hold: true)])
        defer { fixture.stop() }
        let client = try FestivalAPI(baseURL: fixture.origin, transport: MacRecoveryHTTP())
        let socket = URLSessionSyncHintSocket()
        var events: [SyncHintSocketEvent] = []
        for try await event in socket.connect(to: try client.syncHintsURL()) { events.append(event) }
        guard events.count == 3, events.first == .opened,
              case let .hint(first) = events[1], case let .hint(second) = events[2] else {
            Issue.record("Expected two validated hints after the single opened event")
            return
        }
        #expect(first.isHello)
        #expect(first.positions["artwork"]?.revision == 2)
        #expect(second.seq == 4)
        #expect(second.publicationId == 8)
        #expect(second.positions["songs"]?.revision == 3)
        await fixture.finished()
        let request = try #require(fixture.requests.values.first)
        #expect(request.hasPrefix("GET /api/sync/ws?v=1 HTTP/1.1\r\n"))
        #expect(!request.lowercased().contains("x-api-key:"))
        #expect(!request.lowercased().contains("x-fst-selected"))
        #expect(!request.lowercased().contains("cookie:"))
    }

    @Test("the hint socket surfaces upgrade rejection and cancels a connected reader")
    func hintSocketRejectionAndCancellation() async throws {
        let rejection = try MacRecoverySocket(scripts: [.reject(426, [:])])
        defer { rejection.stop() }
        let rejectClient = try FestivalAPI(baseURL: rejection.origin, transport: MacRecoveryHTTP())
        var rejected: [SyncHintSocketEvent] = []
        for try await event in URLSessionSyncHintSocket().connect(to: try rejectClient.syncHintsURL()) {
            rejected.append(event)
        }
        #expect(rejected == [.unsupported])
        await rejection.finished()

        let busy = try MacRecoverySocket(scripts: [.reject(429, ["Retry-After": "17"])])
        defer { busy.stop() }
        let busyClient = try FestivalAPI(baseURL: busy.origin, transport: MacRecoveryHTTP())
        do {
            for try await _ in URLSessionSyncHintSocket().connect(to: try busyClient.syncHintsURL()) {}
            Issue.record("Expected the busy upgrade to throw")
        } catch let error as SyncHintSocketHTTPError {
            #expect(error == SyncHintSocketHTTPError(status: 429, retryAfter: 17))
        }
        await busy.finished()

        let fixture = try MacRecoverySocket(scripts: [.upgrade([.text("not json")], hold: true)])
        defer { fixture.stop() }
        let client = try FestivalAPI(baseURL: fixture.origin, transport: MacRecoveryHTTP())
        let opened = MacRecoverySignal()
        let task = Task {
            do {
                for try await event in URLSessionSyncHintSocket().connect(to: try client.syncHintsURL()) {
                    if event == .opened { opened.send() }
                }
            } catch {
                Issue.record("An opened, cancelled reader should finish without a transport error: \(error)")
            }
        }
        #expect(await opened.wait())
        task.cancel()
        await task.value
        await fixture.finished()
    }

    @Test("the publication socket keeps unrelated binary frames and closes normally")
    func publicationSocketFrames() async throws {
        let fixture = try MacRecoverySocket(scripts: [.upgrade([
            .binary(Data("invalid".utf8)),
            .text(#"{"type":"shop_snapshot","songs":[]}"#),
            .binary(Data(#"{"type":"publication_changed","publicationId":8}"#.utf8)),
            .close,
        ], hold: true)])
        defer { fixture.stop() }
        let client = try FestivalAPI(baseURL: fixture.origin, transport: MacRecoveryHTTP())
        var events: [PublicationSocketEvent] = []
        for try await event in URLSessionPublicationLiveSocket().connect(to: try client.liveUpdatesURL(publicationId: 7)) {
            events.append(event)
        }
        #expect(events.first == .opened)
        let messages: [PublicationLiveMessage] = events.dropFirst().compactMap { event in
            if case let .message(data) = event { return PublicationLiveMessage.parse(data) }
            return nil
        }
        #expect(messages == [.other, .other, .publicationChanged(8)])
        await fixture.finished()
        let request = try #require(fixture.requests.values.first)
        #expect(request.hasPrefix("GET /api/ws?publicationId=7 HTTP/1.1\r\n"))
        #expect(!request.lowercased().contains("x-api-key:"))
        #expect(!request.lowercased().contains("x-fst-selected"))
    }

    @Test("refresh and URL failures back off; a new change reconnects immediately, then a repeated change waits")
    func liveRecoveryAndConflict() async throws {
        let trace = MacRecoveryTrace()
        let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:1234")), transport: MacRecoveryHTTP())
        let refreshes: [Result<Int, FestivalAPIError>] = [
            .failure(.httpStatus(409)), .success(7), .success(8), .success(8), .success(9),
        ]
        let failure = NSError(domain: "fixture", code: 1)
        await PublicationLiveUpdates.run(
            refresh: {
                trace.add("refresh")
                let index = trace.next("refresh") - 1
                return try refreshes[index].get()
            },
            url: { id in
                trace.add("url:\(id)")
                if id == 7 { throw FestivalAPIError.invalidResource }
                return try client.liveUpdatesURL(publicationId: id)
            },
            connect: { url in
                trace.add("connect:\(url.query ?? "")")
                let connectCount = trace.next("connect")
                if connectCount == 1 {
                    return MacRecoveryStream.events([
                        .opened, .message(Data("invalid".utf8)),
                        .message(Data(#"{"type":"shop_snapshot"}"#.utf8)),
                        .message(Data(#"{"type":"publication_changed","publicationId":999}"#.utf8)),
                    ])
                }
                if connectCount == 2 {
                    return MacRecoveryStream.events([
                        .opened, .message(Data(#"{"type":"publication_changed"}"#.utf8)),
                    ])
                }
                return MacRecoveryStream.events([.opened], failure: failure)
            },
            sleep: { delay in
                trace.add("sleep:\(delay.components.seconds)")
                let sleepCount = trace.next("sleep")
                if sleepCount == 4 { throw CancellationError() }
            }
        )
        #expect(trace.values == [
            "refresh", "sleep:1", "refresh", "url:7", "sleep:2",
            "refresh", "url:8", "connect:publicationId=8",
            "refresh", "url:8", "connect:publicationId=8", "sleep:1",
            "refresh", "url:9", "connect:publicationId=9", "sleep:1",
        ])
    }

    @Test("a failed refresh clears a previous change, and retries use the last generation safely")
    func liveFailedRefreshAndRepeatedChange() async throws {
        let trace = MacRecoveryTrace()
        let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:1234")), transport: MacRecoveryHTTP())
        let publications: [Result<Int, FestivalAPIError>] = [
            .success(7), .success(7), .failure(.httpStatus(409)), .success(7), .success(7),
        ]
        await PublicationLiveUpdates.run(
            refresh: {
                let index = trace.next("refresh") - 1
                return try publications[index].get()
            },
            url: { try client.liveUpdatesURL(publicationId: $0) },
            connect: { url in
                trace.add(url.query ?? "")
                _ = trace.next("connect")
                return MacRecoveryStream.events([
                    .opened, .message(Data(#"{"type":"publication_changed"}"#.utf8)),
                ])
            },
            sleep: { delay in
                trace.add("sleep:\(delay.components.seconds)")
                let sleepCount = trace.next("sleep")
                if sleepCount == 3 { throw CancellationError() }
            }
        )
        #expect(trace.values == [
            "publicationId=7", "publicationId=7", "sleep:1",
            "sleep:2", "publicationId=7", "publicationId=7", "sleep:1",
        ])
    }

    @Test("cancellation stops a pending socket and a pending backoff without a later refresh")
    func liveCancellation() async throws {
        let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:1234")), transport: MacRecoveryHTTP())
        let connected = MacRecoverySignal()
        let terminated = MacRecoverySignal()
        let trace = MacRecoveryTrace()
        let held = AsyncThrowingStream<PublicationSocketEvent, any Error>.makeStream()
        let heldStream = held.stream
        let heldContinuation = held.continuation
        heldContinuation.onTermination = { _ in terminated.send() }
        let pending = Task {
            await PublicationLiveUpdates.run(
                refresh: { trace.add("refresh"); return 7 },
                url: { try client.liveUpdatesURL(publicationId: $0) },
                connect: { _ in
                    trace.add("connect")
                    heldContinuation.yield(.opened)
                    connected.send()
                    return heldStream
                },
                sleep: { _ in trace.add("sleep") }
            )
        }
        #expect(await connected.wait())
        pending.cancel()
        await pending.value
        #expect(await terminated.wait())
        #expect(trace.values == ["refresh", "connect"])

        let sleeping = MacRecoverySignal()
        let retry = Task {
            await PublicationLiveUpdates.run(
                refresh: { trace.add("retry-refresh"); return 7 },
                url: { try client.liveUpdatesURL(publicationId: $0) },
                connect: { _ in MacRecoveryStream.events([], failure: URLError(.cannotConnectToHost)) },
                sleep: { delay in
                    trace.add("retry:\(delay.components.seconds)")
                    sleeping.send()
                    try await Task.sleep(for: .seconds(60))
                }
            )
        }
        #expect(await sleeping.wait())
        retry.cancel()
        await retry.value
        #expect(trace.values == ["refresh", "connect", "retry-refresh", "retry:1"])
    }
}

// MARK: - Deterministic in-process fixtures

private struct MacRecoveryHTTP: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        throw URLError(.unsupportedURL)
    }
}

private func recoveryDisposition(_ result: URLSessionSyncHintSocket.FailureDisposition) -> String {
    switch result {
    case .unsupported: return "unsupported"
    case .busy: return "busy"
    case .closed: return "closed"
    case .transport: return "transport"
    }
}

private func recoveryBusy(_ result: URLSessionSyncHintSocket.FailureDisposition) throws -> SyncHintSocketHTTPError {
    guard case let .busy(error) = result else {
        throw MacRecoveryError.unexpected("Expected a busy upgrade")
    }
    return error
}

private enum MacRecoveryError: Error, Sendable {
    case unexpected(String)
}

private final class MacRecoveryTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []
    private var counters: [String: Int] = [:]

    var values: [String] { lock.withLock { entries } }

    func add(_ value: String) {
        lock.withLock { entries.append(value) }
    }

    func next(_ key: String) -> Int {
        lock.withLock {
            let next = (counters[key] ?? 0) + 1
            counters[key] = next
            return next
        }
    }
}

private struct MacRecoverySignal: Sendable {
    private let pair = AsyncStream<Void>.makeStream()

    func send() { pair.continuation.yield(()) }

    func wait() async -> Bool {
        let timer = Task {
            do {
                try await Task.sleep(for: .seconds(5))
                pair.continuation.finish()
            } catch {}
        }
        defer { timer.cancel() }
        for await _ in pair.stream { return true }
        return false
    }
}

private enum MacRecoveryStream {
    static func events(
        _ events: [PublicationSocketEvent], failure: (any Error)? = nil
    ) -> AsyncThrowingStream<PublicationSocketEvent, any Error> {
        AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish(throwing: failure)
        }
    }
}

private struct MacRecoveryFrame: Sendable {
    let opcode: UInt8
    let data: Data

    static func text(_ value: String) -> Self { .init(opcode: 1, data: Data(value.utf8)) }
    static func binary(_ value: Data) -> Self { .init(opcode: 2, data: value) }
    static let close = Self(opcode: 8, data: Data([3, 232]))

    func encoded() -> Data {
        var data = Data([0x80 | opcode])
        if self.data.count < 126 {
            data.append(UInt8(self.data.count))
        } else if self.data.count <= 65_535 {
            data.append(126)
            data.append(UInt8(self.data.count >> 8))
            data.append(UInt8(self.data.count & 255))
        } else {
            data.append(127)
            for shift in stride(from: 56, through: 0, by: -8) {
                data.append(UInt8((self.data.count >> shift) & 255))
            }
        }
        data.append(self.data)
        return data
    }
}

private enum MacRecoveryScript: Sendable {
    case reject(Int, [String: String])
    case upgrade([MacRecoveryFrame], hold: Bool)
}

private final class MacRecoverySocket: @unchecked Sendable {
    let origin: URL
    let requests = MacRecoveryTrace()
    private let listener: Int32
    private let worker: Task<Void, Never>

    init(scripts: [MacRecoveryScript]) throws {
        let listener = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard listener >= 0 else { throw MacRecoveryError.unexpected("Could not create fixture socket") }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        var name = sockaddr_in()
        var nameLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &name) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(listener, $0, &nameLength)
            }
        }
        guard bound == 0, Darwin.listen(listener, 8) == 0, named == 0,
              let origin = URL(string: "http://127.0.0.1:\(UInt16(bigEndian: name.sin_port))") else {
            Darwin.close(listener)
            throw MacRecoveryError.unexpected("Could not bind fixture socket")
        }
        self.listener = listener
        self.origin = origin
        let requests = self.requests
        worker = Task.detached {
            for script in scripts {
                let connection = Darwin.accept(listener, nil, nil)
                guard connection >= 0 else { break }
                var timeout = timeval(tv_sec: 3, tv_usec: 0)
                _ = withUnsafePointer(to: &timeout) { pointer in
                    Darwin.setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, pointer, socklen_t(MemoryLayout<timeval>.size))
                }
                if let request = Self.request(connection) {
                    requests.add(request)
                    Self.respond(connection, script: script, request: request)
                }
                Darwin.close(connection)
            }
        }
    }

    func stop() {
        _ = Darwin.shutdown(listener, SHUT_RDWR)
        Darwin.close(listener)
    }

    func finished() async { await worker.value }

    private static func request(_ connection: Int32) -> String? {
        var data = Data()
        var byte: UInt8 = 0
        while data.count < 32_768, Darwin.recv(connection, &byte, 1, 0) == 1 {
            data.append(byte)
            if data.suffix(4) == Data([13, 10, 13, 10]) { return String(data: data, encoding: .utf8) }
        }
        return nil
    }

    private static func respond(_ connection: Int32, script: MacRecoveryScript, request: String) {
        switch script {
        case let .reject(status, headers):
            var response = "HTTP/1.1 \(status) Fixture\r\nContent-Length: 0\r\nConnection: close\r\n"
            for (key, value) in headers { response += "\(key): \(value)\r\n" }
            response += "\r\n"
            send(Data(response.utf8), to: connection)
        case let .upgrade(frames, hold):
            let key = request.components(separatedBy: "\r\n").compactMap { line -> String? in
                let parts = line.components(separatedBy: ":")
                guard parts.count >= 2, parts[0].lowercased() == "sec-websocket-key" else { return nil }
                return parts.dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces)
            }.first ?? ""
            let hash = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
            let response = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                + "Sec-WebSocket-Accept: \(Data(hash).base64EncodedString())\r\n\r\n"
            send(Data(response.utf8), to: connection)
            for frame in frames { send(frame.encoded(), to: connection) }
            if hold {
                var byte: UInt8 = 0
                _ = Darwin.recv(connection, &byte, 1, 0)
            }
        }
    }

    private static func send(_ data: Data, to connection: Int32) {
        data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            var offset = 0
            while offset < data.count {
                let written = Darwin.send(connection, base.advanced(by: offset), data.count - offset, 0)
                guard written > 0 else { return }
                offset += written
            }
        }
    }
}
