import Foundation
import Testing
@testable import FestivalCore

/// This opt-in integration test mutates only the local fixture's fault controls.
@Test(.enabled(if: ProcessInfo.processInfo.environment["FST_RESILIENCE_LOOPBACK"] == "1"))
func loopbackFaultScenariosExerciseFestivalAPI() async throws {
    let base = URL(string: "http://127.0.0.1:18787")!
    let client = try FestivalAPI(baseURL: base, fastRetryDelay: .zero)

    func scenario(_ value: String?) async throws {
        var request = URLRequest(url: base.appendingPathComponent("__fixture__/scenario"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["scenario": value as Any? ?? NSNull()])
        let (_, response) = try await URLSession.shared.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
    }

    try await scenario("paths-operational-no-pub-header")
    let path = try await client.read(.path(songId: "fixture-pulse", instrument: .lead,
                                           difficulty: .expert, display: .image))
    #expect(path.publicationId == nil)
    #expect(!path.data.isEmpty)

    try await scenario("transient-commit-503-then-200")
    #expect(!(try await client.read(.songs)).data.isEmpty)

    try await scenario(nil)
    let rivals = PublicEndpoint.rivals(.all(accountId: "fixture-riv-ranked"))
    let bands = PublicEndpoint.songBandLeaderboards(songId: "fixture-pulse", top: 10, accountId: nil)
    let loadedRivals = try await client.read(rivals)
    let loadedBands = try await client.read(bands)
    try await scenario("scrape-freeze-rivals")
    #expect(try await client.read(rivals).data == loadedRivals.data)
    try await scenario("scrape-freeze-bands")
    #expect(try await client.read(bands).data == loadedBands.data)

    try await scenario("service-down-503")
    await #expect(throws: FestivalAPIError.unavailable(retryAfter: "30")) {
        try await client.read(.songs)
    }
    try await scenario("publication-rollover-staggered")
    #expect(try await client.publication(force: true).publicationId == 8)
    #expect(try await client.read(.songs).observedPublicationId == 8)
    #expect(try await client.read(.shop).observedPublicationId == 8)
    try await scenario(nil)
}
