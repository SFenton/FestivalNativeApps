#if os(macOS) && DEBUG
import Foundation
import Testing
import FestivalCore
@testable import FestivalAppSupport

@Suite("Native Mac perf isolation")
struct AKPerfIsolationTests {
    @Test func numericLoopbackRequiresAnExplicitPortAndNoAuthorityOrPath() throws {
        for value in ["http://127.0.0.1:8765", "http://127.1.2.3:1", "http://[::1]:65535"] {
            #expect(try FestivalProbeIsolation.origin(environment: ["FST_API_BASE_URL": value]).absoluteString == value)
        }
        for value in ["https://festivalscoretracker.com", "http://localhost:8765", "http://127.0.0.1",
                      "http://127.0.0.1:0", "http://127.0.0.1:65536", "http://192.168.1.1:80",
                      "http://127.0.0.1:80/path", "http://user@127.0.0.1:80", "http://127.0.0.1:80?x=1"] {
            #expect(throws: FestivalAPIError.self) { try FestivalProbeIsolation.origin(environment: ["FST_API_BASE_URL": value]) }
        }
        #expect(throws: FestivalAPIError.self) { try FestivalProbeIsolation.origin(environment: [:]) }
    }

    @Test func isolatedRootMustExistAndMatchTheEffectiveHome() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fst-mac-perf-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let env = ["FST_MAC_PERF_ROOT": root.path, "CFFIXED_USER_HOME": root.path]
        #expect(try FestivalProbeIsolation.root(environment: env, home: root.path) == root)
        #expect(throws: FestivalAPIError.self) { try FestivalProbeIsolation.root(environment: env, home: "/Users/other") }
        #expect(throws: FestivalAPIError.self) { try FestivalProbeIsolation.root(environment: [:], home: root.path) }
        #expect(throws: FestivalAPIError.self) { try FestivalProbeIsolation.root(environment: env, home: "/tmp") }
        #expect(throws: FestivalAPIError.self) { try FestivalProbeIsolation.root(
            environment: ["FST_MAC_PERF_ROOT": root.path, "CFFIXED_USER_HOME": "/Users/other"], home: root.path) }
        let missing = root.appendingPathComponent("fst-mac-perf-missing")
        #expect(throws: FestivalAPIError.self) { try FestivalProbeIsolation.root(
            environment: ["FST_MAC_PERF_ROOT": missing.path, "CFFIXED_USER_HOME": missing.path], home: missing.path) }
    }

    @Test func macTempAliasesAreEquivalentButLinksAndUnsafeRootsAreRejected() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("fst-mac-perf-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let root = parent.appendingPathComponent("fst-mac-perf-root", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let raw = root.path
        let alias = raw.hasPrefix("/private/") ? String(raw.dropFirst("/private".count)) : "/private" + raw
        #expect(try FestivalProbeIsolation.root(
            environment: ["FST_MAC_PERF_ROOT": raw, "CFFIXED_USER_HOME": alias], home: alias).path == raw)
        #expect(try FestivalProbeIsolation.root(
            environment: ["FST_MAC_PERF_ROOT": alias, "CFFIXED_USER_HOME": raw], home: alias).path == alias)

        let home = parent.appendingPathComponent("private-home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let link = parent.appendingPathComponent("fst-mac-perf-link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: home)
        #expect(throws: FestivalAPIError.self) { try FestivalProbeIsolation.root(
            environment: ["FST_MAC_PERF_ROOT": link.path, "CFFIXED_USER_HOME": link.path], home: link.path) }
        let ancestor = parent.appendingPathComponent("redirect", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: ancestor, withDestinationURL: home)
        let nested = home.appendingPathComponent("fst-mac-perf-nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let throughLink = ancestor.appendingPathComponent(nested.lastPathComponent)
        #expect(throws: FestivalAPIError.self) { try FestivalProbeIsolation.root(
            environment: ["FST_MAC_PERF_ROOT": throughLink.path, "CFFIXED_USER_HOME": throughLink.path],
            home: throughLink.path) }

        let file = parent.appendingPathComponent("fst-mac-perf-file")
        try Data().write(to: file)
        for path in [file.path, parent.path + "/./fst-mac-perf-root", parent.path + "/../fst-mac-perf-root",
                     "/Users/other/fst-mac-perf-fixture", "/private/tmp/fst-mac-perf-",
                     "/private/tmp/fst-mac-perf-bad/name/fst-mac-perf-valid/../../fst-mac-perf-valid"] {
            #expect(throws: FestivalAPIError.self) { try FestivalProbeIsolation.root(
                environment: ["FST_MAC_PERF_ROOT": path, "CFFIXED_USER_HOME": path], home: path) }
        }
    }

    @Test func transportRejectsOtherOriginsBeforeAnyNetwork() async throws {
        let origin = try FestivalProbeIsolation.origin(environment: ["FST_API_BASE_URL": "http://127.0.0.1:8765"])
        let transport = try FestivalProbeIsolation.transport(environment: ["FST_API_BASE_URL": origin.absoluteString])
        #expect(FestivalProbeIsolation.allows(URL(string: "http://127.0.0.1:8765/__fixture__/art/a.png")!, origin: origin))
        for value in ["https://cdn2.unrealengine.com/a.png", "http://127.0.0.1:8766/a.png", "http://localhost:8765/a.png"] {
            let request = URLRequest(url: URL(string: value)!)
            #expect(!FestivalProbeIsolation.allows(request.url!, origin: origin))
            await #expect(throws: FestivalAPIError.self) { try await transport.send(request) }
        }
    }

    @Test func transportRedirectFixtureCannotEscapeItsExactOrigin() async throws {
        let origin = try FestivalProbeIsolation.origin(environment: ["FST_API_BASE_URL": "http://127.0.0.1:8765"])
        let transport = try FestivalProbeIsolation.transport(environment: ["FST_API_BASE_URL": origin.absoluteString])
        let delegate = try #require(transport as? ProbeTransport)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: origin)
        let response = try #require(HTTPURLResponse(url: origin, statusCode: 302, httpVersion: "HTTP/1.1",
                                                     headerFields: ["Location": "/fixture"]))
        let safe = URLRequest(url: origin.appendingPathComponent("fixture"))
        let forwarded = await delegate.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: safe)
        #expect(forwarded?.url == safe.url)
        for address in ["https://festivalscoretracker.com/fixture", "http://127.0.0.1:8766/fixture",
                        "http://localhost:8765/fixture", "http://127.0.0.2:8765/fixture",
                        "http://user@127.0.0.1:8765/fixture", "http://127.0.0.1:8765/fixture#fragment"] {
            let request = URLRequest(url: try #require(URL(string: address)))
            let forwarded = await delegate.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: request)
            #expect(forwarded == nil)
        }
    }

    @Test func transportFollowsOnlySameOriginRedirectsFromAPrivateHTTPFixture() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-c", #"""
        import http.server
        class Fixture(http.server.BaseHTTPRequestHandler):
            forbidden = 0
            def do_GET(self):
                if self.path == "/safe":
                    self.send_response(302)
                    self.send_header("Location", "/target")
                elif self.path == "/unsafe":
                    self.send_response(302)
                    self.send_header("Location", f"http://localhost:{self.server.server_port}/forbidden")
                else:
                    self.send_response(200)
                self.end_headers()
                if self.path == "/target":
                    self.wfile.write(b"target")
                elif self.path == "/forbidden":
                    type(self).forbidden += 1
                    self.wfile.write(b"forbidden")
                elif self.path == "/hits":
                    self.wfile.write(str(type(self).forbidden).encode())
            def log_message(self, *_):
                pass
        server = http.server.HTTPServer(("127.0.0.1", 0), Fixture)
        print(server.server_port, flush=True)
        server.timeout = 15
        for _ in range(4):
            server.handle_request()
        """#]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        let ready = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        let port = try #require(Int(ready.trimmingCharacters(in: .whitespacesAndNewlines)))
        let origin = try #require(URL(string: "http://127.0.0.1:\(port)"))
        let transport = try FestivalProbeIsolation.transport(environment: ["FST_API_BASE_URL": origin.absoluteString])
        let safe = try await transport.send(URLRequest(url: origin.appendingPathComponent("safe")))
        #expect(safe.status == 200)
        #expect(String(decoding: safe.data, as: UTF8.self) == "target")
        let unsafe = try await transport.send(URLRequest(url: origin.appendingPathComponent("unsafe")))
        #expect(unsafe.status == 302)
        let hits = try await transport.send(URLRequest(url: origin.appendingPathComponent("hits")))
        #expect(String(decoding: hits.data, as: UTF8.self) == "0")
    }

    @Test(.enabled(if: AKPerfIsolationTests.probeExecutable() != nil))
    func invalidProbeLaunchExitsBeforeTouchingPrivateDefaultsOrDisk() throws {
        let executable = try #require(Self.probeExecutable())
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("fst-mac-perf-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let root = parent.appendingPathComponent("fst-mac-perf-root", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let preferences = root.appendingPathComponent("Library/Preferences", isDirectory: true)
        try FileManager.default.createDirectory(at: preferences, withIntermediateDirectories: true)
        let marker = preferences.appendingPathComponent("com.sfenton.festivalscoretracker.mac.plist")
        let sentinel = try PropertyListSerialization.data(fromPropertyList: ["fst.probe.fixture": "private fixture sentinel"],
                                                          format: .xml, options: 0)
        try sentinel.write(to: marker)
        let link = parent.appendingPathComponent("fst-mac-perf-link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)

        for (origin, target) in [("https://127.0.0.1:1", root.path), ("http://127.0.0.1:1", link.path)] {
            var environment = ProcessInfo.processInfo.environment
            for key in environment.keys where key.hasPrefix("FST_") || key.hasPrefix("SIMCTL_CHILD_FST_") {
                environment.removeValue(forKey: key)
            }
            environment["HOME"] = target
            environment["CFFIXED_USER_HOME"] = target
            environment["FST_MAC_PERF_ROOT"] = target
            environment["FST_API_BASE_URL"] = origin
            environment["FST_MAC_PERF_PAGE"] = "songs"
            let process = Process()
            process.executableURL = executable
            process.arguments = ["-ApplePersistenceIgnoreState", "YES"]
            process.environment = environment
            process.standardOutput = FileHandle.nullDevice
            let errors = Pipe()
            process.standardError = errors
            try process.run()
            let deadline = Date().addingTimeInterval(15)
            while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            #expect(process.terminationStatus == 64)
            #expect(message.contains("explicit numeric loopback and isolated home/root required"))
            let stored = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: marker),
                                                                             format: nil) as? [String: String])
            #expect(stored["fst.probe.fixture"] == "private fixture sentinel")
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Sync").path))
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("ready.json").path))
        }
    }

    /// Runs process evidence only against a probe built from the current source.
    static func probeExecutable() -> URL? {
        let source = URL(fileURLWithPath: #filePath)
        let apple = source.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let executable = apple.appendingPathComponent("DerivedData/mac-perf/Build/Products/Release/FestivalDesktop.app/Contents/MacOS/FestivalDesktop")
        guard FileManager.default.isExecutableFile(atPath: executable.path),
              let binary = try? FileManager.default.attributesOfItem(atPath: executable.path),
              let sourceAttributes = try? FileManager.default.attributesOfItem(atPath: source.path),
              let built = binary[.modificationDate] as? Date,
              let changed = sourceAttributes[.modificationDate] as? Date,
              built >= changed else { return nil }
        return executable
    }
}
#endif
