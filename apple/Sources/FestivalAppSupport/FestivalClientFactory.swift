import FestivalCore
import Foundation

package enum FestivalClientFactory {
    /// Use the public HTTPS service unless Debug explicitly selects a fixture.
    ///
    /// - Parameter environment: Launch environment containing optional debug fixture choices.
    /// - Returns: One keyless publication-aware client for the selected origin.
    /// - Throws: Invalid service URLs, unsupported fixture scenarios or insecure origins.
    package static func makeClient(environment: [String: String]) throws -> FestivalAPI {
        let url = try baseURL(environment: environment)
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
    }

    /// Resolve the selected public service origin for cache key isolation.
    ///
    /// - Parameter environment: Launch environment.
    /// - Returns: The production or loopback fixture base URL.
    /// - Throws: Invalid URL text.
    package static func baseURL(environment: [String: String]) throws -> URL {
        #if DEBUG
        let address = environment["FST_API_BASE_URL"]
            ?? "https://festivalscoretracker.com"
        #else
        let address = "https://festivalscoretracker.com"
        #endif
        guard let url = URL(string: address) else {
            throw FestivalAPIError.invalidResource
        }
        return url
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
