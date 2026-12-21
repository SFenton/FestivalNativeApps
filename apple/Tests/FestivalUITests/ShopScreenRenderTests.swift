#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

enum HostedShopScenario: Sendable {
    case populated
    case empty
    case unavailable
}

actor HostedShopTransport: HTTPTransport {
    let scenario: HostedShopScenario
    let offers: Data
    let catalogue: Data
    let player: Data?
    let rolloverPlayer: Data?
    let rolloverOffers: Data?
    let failSongsAfterRollover: Bool
    private var generation = 7
    private var requests: [(generation: Int, path: String)] = []

    /// Pin a synthetic Shop feed and optional catalogue to one publication.
    ///
    /// - Parameters:
    ///   - scenario: Populated, verified empty or real HTTP failure.
    ///   - offers: Original local Shop JSON, not a production response.
    ///   - catalogue: Matching original synthetic Songs JSON.
    ///   - player: Optional fixture player profile for selected Songs renders.
    ///   - rolloverPlayer: Distinct selected score bytes after the generation changes.
    ///   - rolloverOffers: Changed Shop membership only after a test advances publication.
    ///   - failSongsAfterRollover: Reproduce a retained old catalogue after generation eight.
    init(
        scenario: HostedShopScenario, offers: Data, catalogue: Data,
        player: Data? = nil, rolloverPlayer: Data? = nil,
        rolloverOffers: Data? = nil,
        failSongsAfterRollover: Bool = false
    ) {
        self.scenario = scenario
        self.offers = offers
        self.catalogue = catalogue
        self.player = player
        self.rolloverPlayer = rolloverPlayer
        self.rolloverOffers = rolloverOffers
        self.failSongsAfterRollover = failSongsAfterRollover
    }

    /// Reject writes, privileged headers, wrong generations and non-fixture reads.
    ///
    /// - Parameter request: One native public GET made while the sheet is hosted.
    /// - Returns: Pinned publication, validated offers or explicit HTTP 503.
    /// - Throws: Unsafe method, headers, route or catalogue access.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else {
            throw FestivalAPIError.invalidResponse
        }
        if url.path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(generation),"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        guard request.value(forHTTPHeaderField: "X-FST-Publication-Id")
                == String(generation) else {
            throw FestivalAPIError.invalidPublication
        }
        requests.append((generation, url.path))
        switch url.path {
        case "/api/shop":
            switch scenario {
            case .populated:
                if generation == 8 && failSongsAfterRollover
                    && rolloverOffers == nil {
                    throw FestivalAPIError.invalidShop
                }
                return HTTPResult(
                    status: 200,
                    data: generation == 8 ? (rolloverOffers ?? offers) : offers,
                    headers: ["X-FST-Publication-Id": String(generation)]
                )
            case .empty:
                return HTTPResult(
                    status: 200,
                    data: Data(#"{"count":0,"songs":[],"newSongs":[]}"#.utf8),
                    headers: ["X-FST-Publication-Id": String(generation)]
                )
            case .unavailable:
                return HTTPResult(
                    status: 503, data: Data(#"{"status":"fixture_unavailable"}"#.utf8)
                )
            }
        case "/api/songs":
            if generation == 8 && failSongsAfterRollover {
                return HTTPResult(
                    status: 503, data: Data(#"{"status":"fixture_unavailable"}"#.utf8)
                )
            }
            return HTTPResult(
                status: 200, data: catalogue,
                headers: ["X-FST-Publication-Id": String(generation)]
            )
        case "/api/player/fixture-player-2":
            guard let player else { throw FestivalAPIError.invalidResource }
            return HTTPResult(
                status: 200,
                data: generation == 8 ? (rolloverPlayer ?? player) : player,
                headers: ["X-FST-Publication-Id": String(generation)]
            )
        default:
            throw FestivalAPIError.invalidResource
        }
    }

    /// Prove that a verified-empty Shop never asks for irrelevant song details.
    ///
    /// - Returns: Ordered paths read only through the fake transport.
    func recordedPaths() -> [String] { requests.map(\.path) }

    /// Advance only this in-memory fixture after the first generation is proven.
    func advancePublication() { generation = 8 }

    /// Verify the exact generation and route of each synthetic product GET.
    ///
    /// - Returns: Logged generation/route pairs without account or payload content.
    func recordedGenerationPaths() -> [String] {
        requests.map { "\($0.generation):\($0.path)" }
    }
}

/// Resolve original Shop and Songs fixture bytes without a live service.
///
/// - Returns: Publication-compatible synthetic offer and catalogue envelopes.
/// - Throws: Missing checked-in local fixture.
func shopFixtureBytes() throws -> (offers: Data, catalogue: Data) {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    return (
        try Data(contentsOf: root.appendingPathComponent("contracts/fixtures/shop-demo.json")),
        try Data(contentsOf: root.appendingPathComponent("contracts/fixtures/songs-demo.json"))
    )
}

/// Whether a sample is the gold of a New offer's border: the list row's goldStroke
/// pulse held at 0.7 over the card, or the grid card's full gold stroke. A New offer has
/// no gold glyph since issue #562, so its border is the only gold on a Shop page.
func shopNewGold(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> Bool {
    r > 0.6 && g > 0.5 && b < 0.35 && g < r
}

/// Whether a sample is the red of a Leaving Tomorrow offer's border, clock or pill.
func shopLeavingRed(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> Bool {
    r > 0.5 && g < 0.3 && b < 0.35
}

@MainActor
func shopStatusPixels(_ image: CGImage) -> (gold: Int, red: Int) {
    var gold = 0
    var red = 0
    nativeHostedForEachSample(image) { r, g, b in
        if shopNewGold(r, g, b) { gold += 1 }
        if shopLeavingRed(r, g, b) { red += 1 }
    }
    return (gold, red)
}
#endif
