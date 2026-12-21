#if os(macOS)
import AppKit
import Observation
import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fixtures

/// Song Details gate reads and the standalone history read a test can hold back.
private enum HeldRead: Sendable {
    /// The cards' top-ten leaderboard reads.
    case leaderboard
    /// The Item Shop feed.
    case shop
    /// The standalone selected player's Score History read.
    case history

    /// Which held read `request` is, if any.
    ///
    /// - Parameter request: Keyless public GET built by `FestivalAPI`.
    /// - Returns: The read kind, or nil for reads that always pass.
    static func kind(of request: URLRequest) -> Self? {
        let path = request.url?.path ?? ""
        if path.hasPrefix("/api/leaderboard/") { return .leaderboard }
        if path == "/api/shop" { return .shop }
        if path.hasPrefix("/api/player/"), path.hasSuffix("/history") { return .history }
        return nil
    }
}

/// Forwards to the loopback fixture service, holding leaderboard, Item Shop and history
/// reads until released, and optionally failing Shop (the gate's completed-no-offer state).
private actor HeldGateTransport: HTTPTransport {
    private let base = URLSessionHTTPTransport()
    private var holding: Set<HeldRead> = [.leaderboard, .shop, .history]
    private var held: [HeldRead: [CheckedContinuation<Void, Never>]] = [:]
    private var heldReads: [HeldRead: Int] = [:]
    private var finishedReads: [HeldRead: Int] = [:]
    private let failsShop: Bool

    /// - Parameter failsShop: Answer the Shop read with a transport failure.
    init(failsShop: Bool = false) {
        self.failsShop = failsShop
    }

    /// Send `request`, first waiting for its release when it is a held read.
    ///
    /// - Parameter request: Keyless public GET built by `FestivalAPI`.
    /// - Returns: The fixture service's response.
    /// - Throws: Transport failures from the fixture service, or the Shop failure.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let kind = HeldRead.kind(of: request) else { return try await base.send(request) }
        if holding.contains(kind) {
            heldReads[kind, default: 0] += 1
            await withCheckedContinuation { held[kind, default: []].append($0) }
        }
        defer { finishedReads[kind, default: 0] += 1 }
        if kind == .shop, failsShop { throw URLError(.notConnectedToInternet) }
        return try await base.send(request)
    }

    /// Hold `kind` reads again from now on.
    ///
    /// - Parameter kind: Read kind.
    func hold(_ kind: HeldRead) { holding.insert(kind) }

    /// Let every held `kind` read, and later ones, through.
    ///
    /// - Parameter kind: Read kind.
    func release(_ kind: HeldRead) {
        holding.remove(kind)
        held[kind]?.forEach { $0.resume() }
        held[kind] = []
    }

    /// Let every held read through.
    func releaseAll() {
        release(.leaderboard)
        release(.shop)
        release(.history)
    }

    /// `kind` reads held so far.
    ///
    /// - Parameter kind: Read kind.
    /// - Returns: Their count.
    func heldCount(_ kind: HeldRead) -> Int { heldReads[kind, default: 0] }

    /// `kind` reads answered so far.
    ///
    /// - Parameter kind: Read kind.
    /// - Returns: Their count.
    func finishedCount(_ kind: HeldRead) -> Int { finishedReads[kind, default: 0] }
}

/// Every distinct tool count the floating row's front page went through, read once per
/// main-actor turn after a change (so tools that register in one update count once).
@MainActor
private final class PageToolCountRecorder {
    private(set) var counts: [Int] = []
    private let registry: PageToolsRegistry

    init(_ registry: PageToolsRegistry) {
        self.registry = registry
        track()
    }

    private func track() {
        let count = withObservationTracking { registry.frontItems.count } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
        if counts.last != count { counts.append(count) }
    }
}

/// Host Song Details for `fixture-pulse` in a `NavigationStack` above the real
/// floating page-tools row, as on iPhone (its tools register in `registry`).

/// Song Details' tools in floating row order.
private let songDetailToolIDs = ["fst.song-detail.shop", "fst.song-detail.paths", "fst.quick-links.open"]

// MARK: - Tests

/// Song Details' page tools wait for the first-load gate (load-transition R1, #585).
///
/// Item Shop, Paths and Quick Links act on the loaded page, so none registers in the
/// iPhone floating page tools or reaches VoiceOver while the spinner is up. The gate
/// includes the Item Shop read, so the applicable set is known before it appears: the
/// tools register together with the content, in floating row order with their names, each
/// a whole 44 pt slot (HIG Accessibility: "Strive for the platform's recommended minimum
/// control size"), and stay while the cards reload.
@MainActor
@Suite(.serialized) struct SongDetailPageToolsGateTests {
    @Test("The Shop action uses floating, horizontal-bar and rail presentations")
    func shopStyleResolvesPerChrome() {
        #expect(SongDetailShopActionStyle.resolve(floating: true, vertical: false) == .breathing)
        #expect(SongDetailShopActionStyle.resolve(floating: false, vertical: false) == .titledBar)
        #expect(SongDetailShopActionStyle.resolve(floating: false, vertical: true) == .railIcon)
    }
    /// Score History's loading row fills the visible List space below its real header;
    /// it never falls back to GeometryReader's intrinsic ten-point row height.

    /// The reported Song Details first load uses the same visible-region placement as
    /// reload gates, including a separate detail pane and both active fold directions.

    /// Opens Song Details with the Shop unknown (as from a deep link), holding the Shop
    /// response past the card reads: no tool shows early, then all three in one update.

    /// A failed Shop read completes the gate with no offer: the page reveals with its
    /// Shop status notice, and Paths and Quick Links register together.

    /// The rule behind the gate: nothing before the content shows; then Shop only with
    /// an offer, Paths only with a path chart, and Quick Links always.
    @Test func songDetailPageToolsResolveFromTheGate() {
        #expect(SongDetailPageTools.resolve(contentShown: false, hasShopOffer: true, hasPathCharts: true)
            == SongDetailPageTools(shop: false, paths: false, quickLinks: false))
        #expect(SongDetailPageTools.resolve(contentShown: true, hasShopOffer: true, hasPathCharts: true)
            == SongDetailPageTools(shop: true, paths: true, quickLinks: true))
        #expect(SongDetailPageTools.resolve(contentShown: true, hasShopOffer: false, hasPathCharts: false)
            == SongDetailPageTools(shop: false, paths: false, quickLinks: true))
    }

    // MARK: Helpers

    /// A session on the loopback fixture service through `transport`, with its own
    /// settings suite.
    ///
    /// - Parameter transport: The holding transport.
    /// - Returns: The session, its settings and the suite name to remove afterwards.
    private func makeSession(
        _ transport: HeldGateTransport
    ) async throws -> (FestivalSession, UserDefaults, String) {
        let baseURL = try await RivalsMockService.shared.baseURL()
        let client = try FestivalAPI(baseURL: baseURL, transport: transport)
        let suite = "fst.tests.song-detail-tools.\(UUID().uuidString)"
        let storage = try #require(UserDefaults(suiteName: suite))
        return (FestivalSession(factory: { client }, selectionStorage: storage), storage, suite)
    }

    /// Lay out `host` until `condition` holds or 20 s pass.
    ///
    /// - Parameters:
    ///   - host: Hosted Song Details.
    ///   - condition: What to wait for.
    private func waitFor(
        _ host: NSView, _ condition: () async -> Bool
    ) async throws {
        var budget = NativeHostedPollBudget(.seconds(20))
        while await !condition(), !budget.isExhausted {
            host.layoutSubtreeIfNeeded()
            try await budget.sleep(for: .milliseconds(50))
        }
    }

    /// Keep laying out `host` for `duration`, so anything the page would do next shows.
    ///
    /// - Parameters:
    ///   - host: Hosted Song Details.
    ///   - duration: How long to wait.
    private func idle(_ host: NSView, for duration: Duration) async throws {
        let end = ContinuousClock.now + duration
        while ContinuousClock.now < end {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        host.layoutSubtreeIfNeeded()
    }

    /// No Song Details tool in the floating row or the accessibility tree.
    ///
    /// - Parameters:
    ///   - registry: The floating page tools' registry.
    ///   - host: Hosted Song Details.
    private func expectNoTools(_ registry: PageToolsRegistry, _ host: NSView) {
        #expect(registry.frontItems.isEmpty, "no page tool while the spinner is up")
        let ids = nativeHostedAccessibility(host).identifiers
        #expect(songDetailToolIDs.allSatisfy { !ids.contains($0) }, "\(ids)")
    }
}
#endif
