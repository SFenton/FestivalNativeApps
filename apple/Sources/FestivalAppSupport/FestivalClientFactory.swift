import FestivalCore
import Foundation
#if os(macOS) && (DEBUG || FST_PERF_MAC_DRIVER)
import Darwin
#endif

package enum FestivalClientFactory {
    /// Use the public HTTPS service unless Debug explicitly selects a fixture.
    ///
    /// - Parameter environment: Launch environment containing optional debug fixture choices.
    /// - Returns: One keyless publication-aware client for the selected origin.
    /// - Throws: Invalid service URLs, unsupported fixture scenarios or insecure origins.
    package static func makeClient(environment: [String: String]) throws -> FestivalAPI {
        let url = try baseURL(environment: environment)
        #if os(macOS) && FST_PERF_MAC_DRIVER
        let transport = try FestivalProbeIsolation.transport(environment: environment)
        return try FestivalAPI(baseURL: url, transport: transport)
        #else
        #if DEBUG
        let scenario = try fixtureScenario(environment: environment)
        if environment["FST_DEBUG_FORCE_FREEZE"] == "1" {
            return try FestivalAPI(
                baseURL: url, fixtureScenario: scenario,
                transport: ForcedFreezeTransport(wrapping: URLSessionHTTPTransport())
            )
        }
        return try FestivalAPI(baseURL: url, fixtureScenario: scenario)
        #else
        return try FestivalAPI(baseURL: url)
        #endif
        #endif
    }

    /// Resolve the selected public service origin for cache key isolation.
    ///
    /// - Parameter environment: Launch environment.
    /// - Returns: The production or loopback fixture base URL.
    /// - Throws: Invalid URL text.
    package static func baseURL(environment: [String: String]) throws -> URL {
        #if os(macOS) && FST_PERF_MAC_DRIVER
        return try FestivalProbeIsolation.origin(environment: environment)
        #else
        #if DEBUG
        let address =
            environment["FST_API_BASE_URL"]
            ?? "https://festivalscoretracker.com"
        #else
        let address = "https://festivalscoretracker.com"
        #endif
        guard let url = URL(string: address) else {
            throw FestivalAPIError.invalidResource
        }
        return url
        #endif
    }

    #if DEBUG
    private static func fixtureScenario(
        environment: [String: String]
    ) throws -> FixtureScenario? {
        guard let raw = environment["FST_FIXTURE_SCENARIO"] else { return nil }
        guard let parsed = FixtureScenario(rawValue: raw) else {
            throw FestivalAPIError.invalidResource
        }
        return parsed
    }
    #endif
}

#if os(macOS) && (DEBUG || FST_PERF_MAC_DRIVER)
/// The explicit fixture boundary for the non-distributable AppKit probe.
package enum FestivalProbeIsolation {
    package static let originKey = "FST_API_BASE_URL"
    package static let rootKey = "FST_MAC_PERF_ROOT"
    package static let homeKey = "CFFIXED_USER_HOME"

    /// Resolves only an explicit numeric loopback HTTP origin with an explicit port.
    /// - Parameter environment: The probe process environment.
    /// - Returns: The exact fixture origin, never a production fallback.
    /// - Throws: `FestivalAPIError.invalidResource` for missing or nonfixture origins.
    package static func origin(environment: [String: String]) throws -> URL {
        guard let raw = environment[originKey], let url = URL(string: raw),
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.scheme == "http", let host = parts.host,
            isLoopback(host), let port = parts.port, (1...65_535).contains(port),
            parts.user == nil, parts.password == nil,
            parts.path.isEmpty || parts.path == "/",
            parts.query == nil, parts.fragment == nil
        else {
            throw FestivalAPIError.invalidResource
        }
        return url
    }

    /// Requires a real, isolated defaults home and disk root before any model creation.
    /// - Parameters:
    ///   - environment: The probe process environment.
    ///   - home: Foundation's effective home directory.
    /// - Returns: The existing isolated root; it must not be a filesystem root or a home.
    /// - Throws: `FestivalAPIError.invalidResource` when isolation cannot be proved.
    package static func root(environment: [String: String], home: String) throws -> URL {
        guard let raw = environment[rootKey], raw.hasPrefix("/"), !raw.contains("\0"),
            let fixed = environment[homeKey],
            let expected = isolatedPath(raw),
            isolatedPath(fixed) == expected, isolatedPath(home) == expected
        else {
            throw FestivalAPIError.invalidResource
        }
        let root = URL(fileURLWithPath: raw, isDirectory: true)
        var info = Darwin.stat()
        guard Darwin.lstat(raw, &info) == 0, (info.st_mode & Darwin.S_IFMT) == Darwin.S_IFDIR,
            isolatedPath(root.resolvingSymlinksInPath().path) == expected
        else { throw FestivalAPIError.invalidResource }
        return root
    }

    /// Normalizes only the system temp aliases, never an arbitrary symlink or a user home.
    /// - Parameter raw: An absolute lexical path supplied by the probe.
    /// - Returns: The canonical temp path if it names an isolated probe directory.
    private static func isolatedPath(_ raw: String) -> String? {
        guard raw.hasPrefix("/"), !raw.contains("\0"), !raw.hasSuffix("/") else { return nil }
        let parts = raw.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.dropFirst().contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
            let name = parts.last, name.hasPrefix("fst-mac-perf-"), name.count > "fst-mac-perf-".count,
            name.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                || (97...122).contains($0) || $0 == 45 || $0 == 95 })
        else { return nil }
        if raw.hasPrefix("/private/") { return tempPath(raw) }
        if raw.hasPrefix("/tmp/") { return tempPath("/private" + raw) }
        if raw.hasPrefix("/var/") { return tempPath("/private" + raw) }
        return nil
    }

    /// Restricts the parent to a Mac temp tree, not `/Users` or another shared directory.
    /// - Parameter raw: An absolute path with the `/private` spelling.
    /// - Returns: The same path when its parent is a known temp tree.
    private static func tempPath(_ raw: String) -> String? {
        let parents = ["/private/tmp/", "/private/var/tmp/", "/private/var/folders/"]
        return parents.contains(where: { raw.hasPrefix($0) }) ? raw : nil
    }

    /// Builds an HTTP transport which cannot escape the explicit fixture origin.
    /// - Parameter environment: The probe process environment.
    /// - Returns: An ephemeral transport restricted to the exact origin, including artwork.
    /// - Throws: `FestivalAPIError.invalidResource` when the origin is not numeric loopback.
    package static func transport(environment: [String: String]) throws -> any HTTPTransport {
        try ProbeTransport(origin: origin(environment: environment))
    }

    /// Checks a complete URL against the origin without permitting DNS or another port.
    /// - Parameters:
    ///   - candidate: The request URL.
    ///   - origin: The explicitly configured origin.
    /// - Returns: Whether the candidate belongs to the same numeric HTTP origin.
    package static func allows(_ candidate: URL, origin: URL) -> Bool {
        guard let value = URLComponents(url: candidate, resolvingAgainstBaseURL: false),
            let base = URLComponents(url: origin, resolvingAgainstBaseURL: false),
            let host = value.host, isLoopback(host),
            value.scheme == "http", value.scheme == base.scheme,
            value.host == base.host, value.port == base.port,
            value.user == nil, value.password == nil, value.fragment == nil
        else { return false }
        return true
    }

    private static func isLoopback(_ host: String) -> Bool {
        if host == "::1" || host == "[::1]" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts[0] == "127"
            && parts.allSatisfy {
                let text = String($0)
                return !text.isEmpty && text.utf8.allSatisfy { (48...57).contains($0) }
                    && (text == "0" || !text.hasPrefix("0"))
                    && (Int(text) ?? 256) <= 255
            }
    }
}

final class ProbeTransport: NSObject, HTTPTransport, URLSessionTaskDelegate {
    let origin: URL
    private let wrapped = URLSessionHTTPTransport()

    init(origin: URL) { self.origin = origin }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, FestivalProbeIsolation.allows(url, origin: origin) else {
            throw FestivalAPIError.invalidResource
        }
        return try await wrapped.send(request, delegate: self)
    }

    /// A fixture redirect must not turn a local read into a production request.
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let url = request.url, FestivalProbeIsolation.allows(url, origin: origin) else { return nil }
        return request
    }
}
#endif
