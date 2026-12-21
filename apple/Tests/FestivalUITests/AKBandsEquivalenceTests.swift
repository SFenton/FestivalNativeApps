#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Loopback fixture controls

actor AKBandsTransport: HTTPTransport {
    private let upstream = URLSessionHTTPTransport()
    private var held: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var frozen = Set<String>()
    private var failed = Set<String>()
    private var requests: [String: Int] = [:]
    private var cancelled: [String: Int] = [:]
    private var publication: Int?
    private var pinning = true
    private var responsePublications: [String: Int] = [:]
    private var linkedWorst = false

    func hold(_ path: String) { if held[path] == nil { held[path] = [] } }
    func release(_ path: String) {
        for continuation in held.removeValue(forKey: path) ?? [] { continuation.resume() }
    }
    func freeze(_ path: String) { frozen.insert(path) }
    func fail(_ path: String) { failed.insert(path) }
    func recover(_ path: String) { frozen.remove(path); failed.remove(path) }
    func linkWorst() { linkedWorst = true }
    func count(_ path: String) -> Int { requests[path, default: 0] }
    func cancellations(_ path: String) -> Int { cancelled[path, default: 0] }
    func advance(_ publication: Int, pinning: Bool = true) { self.publication = publication; self.pinning = pinning }
    func responsePublication(_ path: String, _ publication: Int?) { responsePublications[path] = publication }
    private func markCancelled(_ path: String) { cancelled[path, default: 0] += 1 }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true else {
            throw FestivalAPIError.forbiddenRequestHeader
        }
        let path = url.path
        requests[path, default: 0] += 1
        if held[path] != nil {
            await withTaskCancellationHandler {
                await withCheckedContinuation { held[path, default: []].append($0) }
            } onCancel: {
                Task { await self.markCancelled(path) }
            }
        }
        if frozen.contains(path) || failed.contains(path) {
            let headers = frozen.contains(path)
                ? ["X-FST-Publication-Id": publication.map(String.init) ?? request.value(forHTTPHeaderField: "X-FST-Publication-Id") ?? "7",
                   "X-FST-Public-Read-Freeze-Reason": "scrape", "Retry-After": "30"]
                : ["Retry-After": "30"]
            return HTTPResult(status: 503, data: Data(#"{"status":"fixture_failure"}"#.utf8), headers: headers)
        }
        var fixture = request
        if publication != nil {
            fixture.setValue(nil, forHTTPHeaderField: "X-FST-Publication-Id")
            fixture.setValue(nil, forHTTPHeaderField: "If-None-Match")
        }
        var result = try await upstream.send(fixture)
        if let publication {
            if path == "/api/publication" {
                var payload = try #require(try JSONSerialization.jsonObject(with: result.data) as? [String: Any])
                payload["publicationId"] = publication
                payload["pinningEnabled"] = pinning
                result = HTTPResult(status: result.status, data: try JSONSerialization.data(withJSONObject: payload))
            } else if result.status == 200 {
                var headers = ["X-FST-Publication-Id": String(responsePublications[path] ?? publication)]
                if let etag = result.header("ETag") { headers["ETag"] = etag }
                result = HTTPResult(status: result.status, data: result.data, headers: headers)
            }
        }
        guard linkedWorst, path == "/api/rankings/bands/Band_Duets/fixture-team-1/songs",
              result.status == 200 else { return result }
        var payload = try #require(try JSONSerialization.jsonObject(with: result.data) as? [String: Any])
        let worst = try #require(payload["worst"] as? [[String: Any]])
        payload["worst"] = worst.map { row in
            var row = row
            if row["songId"] as? String == "fixture-ghost-song" { row["songId"] = "fixture-orbit" }
            return row
        }
        return HTTPResult(status: result.status, data: try JSONSerialization.data(withJSONObject: payload),
                          headers: ["X-FST-Publication-Id": result.header("X-FST-Publication-Id") ?? "7"])
    }
}

@MainActor
func akBandsSession(_ transport: AKBandsTransport? = nil, player: Bool = false) async throws -> FestivalSession {
    guard let transport else { return try await akJourneySession(player: player) }
    _ = NSApplication.shared
    let origin = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: origin, transport: transport)
    let suite = "fst.tests.ak-bands.\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suite))
    if player {
        storage.set(Data(#"{"accountId":"fixture-player-1","displayName":"Fixture Player 1"}"#.utf8),
                    forKey: SelectedPlayerIdentity.storageKey)
    }
    return FestivalSession(factory: { client }, selectionStorage: storage)
}

@MainActor
private func akBandsContext(_ session: FestivalSession, navigator: AKStateNavigator? = nil,
                            section: FestivalSection = .statistics, surface: AKSurface = .page) -> AKContext {
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator,
                            section: section, surface: surface)
    navigator?.context = context
    return context
}

@MainActor
private func akBandsNode(_ root: NSView, _ id: String) -> AKJourneyAXNode? {
    root.layoutSubtreeIfNeeded()
    return akJourneyAX(root).first { $0.id == id }
}

@MainActor
private func akBandsIndex(_ root: NSView, _ id: String) throws -> Int {
    try #require(akJourneyAX(root).firstIndex { $0.id == id }, "Missing \(id)")
}

@MainActor
private func akBandsText(_ root: NSView) -> [String] {
    let own = (root as? NSTextField).map { [$0.stringValue] } ?? []
    return own + root.subviews.flatMap(akBandsText)
}

@MainActor
private func akBandsRetry(_ root: NSView, _ id: String) throws -> NSButton {
    let host = try #require(qzNativeControl(id, in: root))
    return try #require(host.subviews.flatMap(akBandsButtons).first { $0.title == "Retry" && $0.isEnabled && !$0.isHidden })
}

@MainActor
private func akBandsButtons(_ root: NSView) -> [NSButton] {
    let own = (root as? NSButton).map { [$0] } ?? []
    return own + root.subviews.flatMap(akBandsButtons)
}

@MainActor
func akBandsCount(_ transport: AKBandsTransport, _ path: String, atLeast: Int) async throws {
    var budget = NativeHostedPollBudget(.seconds(12))
    while await transport.count(path) < atLeast, !budget.isExhausted {
        try await budget.sleep(for: .milliseconds(40))
    }
    let count = await transport.count(path)
    try #require(count >= atLeast, "\(path): \(count) requests")
}

@MainActor
private func akBandsBand(_ context: AKContext, team: String = "1") -> AKBandDetailController {
    AKBandDetailController(context: context, bandId: "fixture-band-\(team)", name: "Fixture Band",
                           bandType: "Band_Duets", teamKey: "fixture-team-\(team)")
}

@MainActor
private func akBandsSong(_ session: FestivalSession, id: String = "fixture-pulse") async throws -> Song {
    try #require(try await session.catalog().catalog.songs.first { $0.songId == id })
}

@MainActor
private func akBandsDescends(_ view: NSView, from root: NSView) -> Bool {
    var parent = view.superview
    while let ancestor = parent {
        if ancestor === root { return true }
        parent = ancestor.superview
    }
    return false
}

// MARK: - Native Bands equivalence

@MainActor
@Suite(.serialized)
struct AKBandsEquivalenceTests {
    @Test func landingGatesYourBandsAndOpensPublicRankings() async throws {
        let navigator = AKStateNavigator()
        let session = try await akBandsSession()
        let context = akBandsContext(session, navigator: navigator)
        let landing = AKBandsController(context: context)
        let window = akJourneyWindow(landing, size: CGSize(width: 900, height: 650))
        defer { window.close() }
        for type in BandType.allCases {
            let node = try #require(akBandsNode(landing.view, "fst.bands.rankings.\(type.rawValue)"))
            #expect(node.role == "AXButton" && node.name == type.label && node.enabled)
        }
        #expect(akBandsNode(landing.view, "fst.bands.your-bands") == nil)
        let duos = try #require(qzNativeControl("fst.bands.rankings.Band_Duets", in: landing.view) as? NSButton)
        #expect(duos.accessibilityPerformPress())
        #expect(navigator.pushed.last == .bandRankings(bandType: "Band_Duets"))

        let selected = try await akBandsSession(player: true)
        let selectedNavigator = AKStateNavigator()
        let selectedLanding = AKBandsController(context: akBandsContext(selected, navigator: selectedNavigator))
        let selectedWindow = akJourneyWindow(selectedLanding, size: CGSize(width: 900, height: 650))
        defer { selectedWindow.close() }
        try await akJourneyAwait { akBandsNode(selectedLanding.view, "fst.bands.your-bands") != nil }
        let yours = try #require(akBandsNode(selectedLanding.view, "fst.bands.your-bands"))
        #expect(yours.role == "AXButton" && yours.name == "View Fixture Player 1's Bands" && yours.enabled)
        let control = try #require(qzNativeControl(yours.id, in: selectedLanding.view) as? NSButton)
        #expect(control.accessibilityPerformPress())
        #expect(selectedNavigator.pushed.last == .playerBands(accountId: "fixture-player-1", displayName: "Fixture Player 1", group: .all))
        #expect(akJourneyNamedControls(akJourneyAX(selectedLanding.view)).isEmpty)
    }

    @Test func bandDetailHistoryAndBothCatalogueLinkedSongsAreNativeAndActionable() async throws {
        let transport = AKBandsTransport()
        await transport.linkWorst()
        let session = try await akBandsSession(transport)
        let navigator = AKStateNavigator()
        let band = akBandsBand(akBandsContext(session, navigator: navigator))
        let window = akJourneyWindow(band, size: CGSize(width: 900, height: 1400))
        defer { window.close() }
        try await akJourneyAwait {
            akBandsNode(band.view, "fst.band.song-row.fixture-pulse")?.role == "AXButton"
                && akBandsNode(band.view, "fst.band.song-row.fixture-orbit")?.role == "AXButton"
                && akBandsNode(band.view, "fst.band.rank-history.2024-01-03") != nil
        }
        let ids = ["fst.band.subtitle", "fst.band.members-section.heading", "fst.band.summary-section.heading",
                   "fst.band.statistics-section.heading", "fst.band.history-section.heading",
                   "fst.band.best-songs.heading", "fst.band.worst-songs.heading"]
        let order = try ids.map { try akBandsIndex(band.view, $0) }
        #expect(order == order.sorted())
        let best = try #require(akBandsNode(band.view, "fst.band.song-row.fixture-pulse"))
        let worst = try #require(akBandsNode(band.view, "fst.band.song-row.fixture-orbit"))
        #expect(best.name == "Fixture Pulse, Top 10%, rank 1 of 10" && best.role == "AXButton" && best.value.contains("rank 1 of 10"))
        #expect(worst.name == "Fixture Orbit, Top 80%, rank 8 of 10" && worst.role == "AXButton" && worst.value.contains("rank 8 of 10"))
        #expect(try akBandsIndex(band.view, "fst.band.best-songs.heading") < akBandsIndex(band.view, best.id))
        #expect(try akBandsIndex(band.view, best.id) < akBandsIndex(band.view, "fst.band.worst-songs.heading"))
        #expect(try akBandsIndex(band.view, "fst.band.worst-songs.heading") < akBandsIndex(band.view, worst.id))
        let chart = try #require(akBandsNode(band.view, "fst.band.rank-history.2024-01-03"))
        #expect(chart.role == "AXStaticText" && chart.value.contains("Rank 3"))
        for (id, title, instrument) in [("fst.band.member.fixture-band-1-a", "View Band 1 Member A", "Lead"),
                                         ("fst.band.member.fixture-band-1-b", "View Band 1 Member B", "Bass")] {
            let member = try #require(akBandsNode(band.view, id))
            #expect(member.role == "AXButton" && member.name.hasPrefix(title) && member.enabled && !member.value.isEmpty)
            #expect(member.name == "\(title), \(instrument)" && member.value == instrument)
            let button = try #require(qzNativeControl(id, in: band.view) as? NSButton)
            #expect(button.bounds.height >= 28)
            #expect(button.accessibilityPerformPress())
        }
        #expect(navigator.pushed.suffix(2) == [.player(accountId: "fixture-band-1-a", displayName: "Band 1 Member A"),
                                              .player(accountId: "fixture-band-1-b", displayName: "Band 1 Member B")])
        for (id, songID) in [(best.id, "fixture-pulse"), (worst.id, "fixture-orbit")] {
            let button = try #require(qzNativeControl(id, in: band.view) as? NSButton)
            #expect(button.bounds.height >= 28)
            #expect(button.accessibilityPerformPress())
            guard case let .songDetail(song) = navigator.pushed.last else { Issue.record("Song did not open"); continue }
            #expect(song.songId == songID)
        }
        #expect(akJourneyNamedControls(akJourneyAX(band.view)).isEmpty)
    }

    @Test func emptyBandHistoryAndSongsHaveSeparateNativeStates() async throws {
        let band = akBandsBand(akBandsContext(try await akBandsSession()), team: "2")
        let window = akJourneyWindow(band, size: CGSize(width: 900, height: 1000))
        defer { window.close() }
        try await akJourneyAwait {
            akBandsNode(band.view, "fst.band.history-empty") != nil
                && akBandsNode(band.view, "fst.band.worst-songs-empty") != nil
        }
        #expect(akBandsNode(band.view, "fst.band.history-empty")?.name == "No band rank history yet.")
        #expect(akBandsNode(band.view, "fst.band.best-songs-empty")?.name == "No ranked band songs yet.")
        #expect(akBandsNode(band.view, "fst.band.worst-songs-empty")?.name == "No additional ranked band songs yet.")
        #expect(akBandsNode(band.view, "fst.band.history.error") == nil)
    }

    @Test func nativeBandFailureKeepsServiceStatusAndRetry() async throws {
        let transport = AKBandsTransport()
        let path = "/api/rankings/bands/Band_Duets"
        let band = akBandsBand(akBandsContext(try await akBandsSession(transport)), team: "503")
        let window = akJourneyWindow(band, size: CGSize(width: 900, height: 650))
        defer { window.close() }
        try await akJourneyAwait { akBandsNode(band.view, "fst.band.error") != nil }
        let node = try #require(akBandsNode(band.view, "fst.band.error"))
        #expect(node.name == "Scores are updating")
        #expect(akBandsText(band.view).contains { $0.contains("New scores are being published") })
        let requests = await transport.count(path)
        let retry = try akBandsRetry(band.view, "fst.band.error")
        #expect(retry.accessibilityRole() == .button && retry.isEnabled)
        try akJourneyPress(retry)
        try await akBandsCount(transport, path, atLeast: requests + 1)
        try await akJourneyAwait { akBandsNode(band.view, "fst.band.error") != nil }
    }

    @Test func warmFreezeAndColdFreezeKeepTheRightNativeSongStates() async throws {
        let transport = AKBandsTransport()
        let session = try await akBandsSession(transport)
        let context = akBandsContext(session)
        let band = akBandsBand(context)
        let path = "/api/rankings/bands/Band_Duets/fixture-team-1/songs"
        let window = akJourneyWindow(band, size: CGSize(width: 900, height: 1400))
        defer { window.close() }
        try await akJourneyAwait {
            akBandsNode(band.view, "fst.band.song-row.fixture-pulse") != nil
                && akBandsNode(band.view, "fst.band.song-row.fixture-ghost-song") != nil
        }
        await transport.hold(path)
        await transport.freeze(path)
        defer { Task { await transport.release(path) } }
        let previous = await transport.count(path)
        let refresh = Task { @MainActor in await band.refresh() }
        try await akBandsCount(transport, path, atLeast: previous + 1)
        #expect(akBandsNode(band.view, "fst.band.best-songs-empty") == nil)
        #expect(akBandsNode(band.view, "fst.band.worst-songs-empty") == nil)
        await transport.release(path)
        await refresh.value
        try await akJourneyAwait {
            akBandsNode(band.view, "fst.band.song-row.fixture-ghost-song") != nil
        }
        #expect(akBandsNode(band.view, "fst.band.song-row.fixture-pulse")?.name == "Fixture Pulse, Top 10%, rank 1 of 10")
        #expect(akBandsNode(band.view, "fst.band.best-songs.error") == nil)
        #expect(akBandsNode(band.view, "fst.band.worst-songs.error") == nil)
        #expect(try akBandsIndex(band.view, "fst.band.best-songs.heading") < akBandsIndex(band.view, "fst.band.song-row.fixture-pulse"))
        #expect(try akBandsIndex(band.view, "fst.band.worst-songs.heading") < akBandsIndex(band.view, "fst.band.song-row.fixture-ghost-song"))

        let coldTransport = AKBandsTransport()
        await coldTransport.freeze(path)
        let cold = akBandsBand(akBandsContext(try await akBandsSession(coldTransport)))
        let coldWindow = akJourneyWindow(cold, size: CGSize(width: 900, height: 1400))
        defer { coldWindow.close() }
        try await akJourneyAwait {
            akBandsNode(cold.view, "fst.band.best-songs.error") != nil
                && akBandsNode(cold.view, "fst.band.worst-songs.error") != nil
        }
        for id in ["fst.band.best-songs.error", "fst.band.worst-songs.error"] {
            #expect(akBandsNode(cold.view, id)?.name == "Scores are updating")
            #expect(try akBandsRetry(cold.view, id).isEnabled)
        }
        #expect(akBandsNode(cold.view, "fst.band.summary-section") != nil)
        #expect(akBandsNode(cold.view, "fst.band.best-songs-empty") == nil)
        #expect(akBandsNode(cold.view, "fst.band.worst-songs-empty") == nil)
        #expect(akBandsNode(cold.view, "fst.band.song-row.fixture-pulse") == nil)
    }

    @Test func playerBandsPagerNavigatesAndEmptyPageIsExplicit() async throws {
        let (fixture, origin) = try await RivalsMockService.isolated(arguments: [])
        defer { fixture.terminate() }
        let session = try akJourneySession(origin: origin, account: ("fixture-player-1", "Fixture Player 1"))
        let route = AppRoute.playerBands(accountId: "fixture-player-1", displayName: "Fixture Player 1", group: .all)
        let model = MacAppModel(session: session, storage: nil, initial: .songs, initialRoute: route)
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        window.setContentSize(NSSize(width: 1100, height: 700))
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        let firstID = "fst.player-bands.row.fixture-band-1"
        let trioID = "fst.player-bands.row.fixture-pband-trio-8"
        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(root)
            return nodes.contains { $0.id == firstID && $0.role == "AXButton" && $0.enabled }
                && nodes.contains { $0.id == "fst.player-bands.page-next" && $0.enabled }
        }
        #expect(akJourneyReachableAX(root).first { $0.id == "fst.player-bands.page-info" }?.value == "1 of 2")
        #expect(akJourneyReachableAX(root).first { $0.id == "fst.player-bands.page-previous" }?.enabled == false)
        _ = try akJourneyBitmap(window, name: "edge-23-24-before", reachableOnly: true)
        let next = try #require(qzNativeControl("fst.player-bands.page-next", in: root) as? NSButton)
        try akJourneyPress(next)
        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(root)
            return nodes.contains { $0.id == trioID && $0.name.contains("fixture-pteam-trio-8 Member 0") }
                && nodes.contains { $0.id == "fst.player-bands.page-info" && $0.value == "2 of 2" }
        }
        let pageTwo = akJourneyReachableAX(root)
        let trio = try #require(pageTwo.first { $0.id == trioID })
        #expect(trio.role == "AXButton" && trio.enabled && trio.name.contains("fixture-pteam-trio-8 Member 2"))
        #expect(pageTwo.first { $0.id == "fst.player-bands.page-next" }?.enabled == false)
        #expect(model.navigation.paths[.songs]?.last == route)
        _ = try akJourneyBitmap(window, name: "edge-23-page2", reachableOnly: true)
        print("EDGE_23 trio=\(trio) window=\(window.frame)")

        let previous = try #require(qzNativeControl("fst.player-bands.page-previous", in: root) as? NSButton)
        try akJourneyPress(previous)
        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(root)
            return nodes.contains { $0.id == firstID && $0.name.contains("fixture-team-1 Member 0") }
                && nodes.contains { $0.id == "fst.player-bands.page-info" && $0.value == "1 of 2" }
        }
        let pageOne = akJourneyReachableAX(root)
        let first = try #require(pageOne.first { $0.id == firstID })
        #expect(first.role == "AXButton" && first.enabled && first.name.contains("fixture-team-1 Member 1"))
        #expect(pageOne.first { $0.id == "fst.player-bands.page-previous" }?.enabled == false)
        #expect(model.navigation.paths[.songs]?.last == route)
        _ = try akJourneyBitmap(window, name: "edge-24-page1", reachableOnly: true)
        print("EDGE_24 first=\(first) window=\(window.frame)")

        let empty = AKPlayerBandsController(context: akBandsContext(session), accountId: "fixture-player-2", displayName: "Fixture Player 2", group: .all)
        let emptyWindow = akJourneyWindow(empty, size: CGSize(width: 900, height: 650))
        defer { emptyWindow.close() }
        try await akJourneyAwait { akBandsNode(empty.view, "fst.player-bands.empty") != nil }
        #expect(akBandsNode(empty.view, "fst.player-bands.empty")?.name == "No Bands Yet. No all bands were found.")
        #expect(empty.selectionCount == 0)
        #expect(akBandsNode(empty.view, "fst.player-bands.page-next") == nil)
    }

    /// Drives the public Duos board and its first ranked band to the actual song destination.
    @Test func publicDuosAndRankedBandSongOpenThroughShell() async throws {
        let (fixture, origin) = try await RivalsMockService.isolated(arguments: [])
        defer { fixture.terminate() }
        let session = try akJourneySession(origin: origin, account: ("fixture-player-1", "Fixture Player 1"))
        let model = MacAppModel(session: session, storage: nil, initial: .songs, initialRoute: .bands)
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        window.setContentSize(NSSize(width: 1100, height: 700))
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        let duosID = "fst.bands.rankings.Band_Duets"
        let teamID = "fst.band-rankings.row.fixture-team-1"
        try await akJourneyAwait { akJourneyReachableAX(root).contains { $0.id == duosID && $0.enabled } }
        _ = try akJourneyBitmap(window, name: "edge-25-landing", reachableOnly: true)
        let duos = try #require(qzNativeControl(duosID, in: root) as? NSButton)
        try akJourneyPress(duos)
        try await akJourneyAwait {
            akJourneyReachableAX(root).contains { $0.id == teamID && $0.name.contains("49,500,000") }
        }
        #expect(model.navigation.paths[.songs]?.last == .bandRankings(bandType: "Band_Duets"))
        let team = try #require(akJourneyReachableAX(root).first { $0.id == teamID })
        #expect(team.role == "AXButton" && team.enabled && team.name.contains("Band 1 Member A"))
        _ = try akJourneyBitmap(window, name: "edge-25-duos", reachableOnly: true)
        print("EDGE_25 team=\(team) window=\(window.frame)")

        let row = try #require(qzNativeControl(teamID, in: root))
        try #require(row.isAccessibilityElement())
        try #require(row.accessibilityPerformPress())
        try await akJourneyAwait {
            akJourneyReachableAX(root).contains { $0.id == "fst.band.song-row.fixture-pulse" && $0.role == "AXButton" }
        }
        guard case let .band(_, _, type, teamKey)? = model.navigation.paths[.songs]?.last else {
            Issue.record("Ranked row did not open a band")
            return
        }
        #expect(type == "Band_Duets" && teamKey == "fixture-team-1")
        let pulse = try #require(qzNativeControl("fst.band.song-row.fixture-pulse", in: root) as? NSButton)
        pulse.scrollToVisible(pulse.bounds.insetBy(dx: 0, dy: -70))
        root.layoutSubtreeIfNeeded()
        var ancestor: NSView? = pulse.superview
        while ancestor != nil && !(ancestor is NSScrollView) { ancestor = ancestor?.superview }
        let scroll = try #require(ancestor as? NSScrollView)
        let document = try #require(scroll.documentView)
        #expect(scroll.contentView.documentVisibleRect.contains(pulse.convert(pulse.bounds, to: document)))
        let position = scroll.contentView.bounds.origin
        _ = try akJourneyBitmap(window, name: "edge-26-band", reachableOnly: true)
        try akJourneyPress(pulse)
        try await akJourneyAwait {
            akJourneyReachableAX(root).contains { $0.id == "fst.song-detail.hero-title" && $0.name == "Fixture Pulse" }
        }
        guard case let .songDetail(song)? = model.navigation.paths[.songs]?.last else {
            Issue.record("Band song did not open Song Detail")
            return
        }
        #expect(song.songId == "fixture-pulse")
        let hero = try #require(akJourneyReachableAX(root).first { $0.id == "fst.song-detail.hero-title" })
        _ = try akJourneyBitmap(window, name: "edge-26-song", reachableOnly: true)
        print("EDGE_26 hero=\(hero) window=\(window.frame)")

        let back = try #require(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "fst.toolbar.back" })
        try #require(back.isEnabled)
        try #require(NSApplication.shared.sendAction(try #require(back.action), to: back.target, from: back))
        try await akJourneyAwait {
            guard case let .band(_, _, type, teamKey)? = model.navigation.paths[.songs]?.last else { return false }
            return type == "Band_Duets" && teamKey == "fixture-team-1"
                && akJourneyReachableAX(root).contains { $0.id == "fst.band.song-row.fixture-pulse" }
        }
        #expect(abs(scroll.contentView.bounds.origin.y - position.y) < 1)
        _ = try akJourneyBitmap(window, name: "edge-26-return", reachableOnly: true)
        print("EDGE_26 return-scroll=\(scroll.contentView.bounds.origin) focus=\(String(describing: window.firstResponder))")
    }

    @Test func playerBandsInterruptedReadRestartsOnReturnWithoutMovingASettledPage() async throws {
        let transport = AKBandsTransport()
        let path = "/api/player/fixture-player-1/bands"
        await transport.hold(path)
        defer { Task { await transport.release(path) } }
        let session = try await akBandsSession(transport)
        let bands = AKPlayerBandsController(context: akBandsContext(session), accountId: "fixture-player-1",
                                            displayName: "Fixture Player 1", group: .all)
        let window = akJourneyWindow(bands, size: CGSize(width: 900, height: 650))
        defer { window.close() }
        try await akBandsCount(transport, path, atLeast: 1)
        #expect(akBandsNode(bands.view, "fst.player-bands.loading")?.name == "Loading bands")
        bands.viewDidDisappear()
        bands.viewWillAppear()
        try await akBandsCount(transport, path, atLeast: 2)
        #expect(bands.selectionCount == 0)
        await transport.release(path)
        try await akJourneyAwait { bands.selectionCount == 25 }
        let scroll = try #require(bands.activeScrollView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 180))
        scroll.reflectScrolledClipView(scroll.contentView)
        let position = scroll.contentView.bounds.origin
        let requests = await transport.count(path)
        bands.viewDidDisappear()
        bands.viewWillAppear()
        #expect(await transport.count(path) == requests)
        #expect(bands.selectionCount == 25)
        #expect(scroll.contentView.bounds.origin == position)
        #expect(akBandsNode(bands.view, "fst.player-bands.page-info")?.value == "1 of 2")
    }

    @Test func bandPublicationClearsOldSectionsWhileNewDetailHistoryAndSongsAreHeld() async throws {
        let transport = AKBandsTransport()
        let detail = "/api/rankings/bands/Band_Duets"
        let history = "/api/rankings/bands/Band_Duets/fixture-team-1/history"
        let songs = "/api/rankings/bands/Band_Duets/fixture-team-1/songs"
        let session = try await akBandsSession(transport)
        let band = akBandsBand(akBandsContext(session))
        let window = akJourneyWindow(band, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait {
            akBandsNode(band.view, "fst.band.rank-history.2024-01-03") != nil
                && akBandsNode(band.view, "fst.band.song-row.fixture-pulse")?.role == "AXButton"
        }
        #expect(session.publicationId == 7)
        let scroll = try #require(band.activeScrollView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 120))
        scroll.reflectScrolledClipView(scroll.contentView)
        let position = scroll.contentView.bounds.origin
        #expect(position.y > 0)
        await transport.advance(8)
        _ = try await session.client().publication(force: true)
        await transport.hold(detail); await transport.hold(history); await transport.hold(songs)
        defer { Task {
            await transport.release(detail); await transport.release(history); await transport.release(songs)
        } }
        session.publicationId = 8
        session.publicationRevision += 1
        band.publicationDidChange()
        try await akBandsCount(transport, detail, atLeast: 2)
        #expect(akBandsNode(band.view, "fst.band.loading") != nil)
        #expect(akBandsNode(band.view, "fst.band.summary-section.heading") == nil)
        #expect(akBandsNode(band.view, "fst.band.rank-history.2024-01-03") == nil)
        #expect(akBandsNode(band.view, "fst.band.song-row.fixture-pulse") == nil)
        await transport.release(detail)
        try await akBandsCount(transport, history, atLeast: 2)
        try await akBandsCount(transport, songs, atLeast: 2)
        #expect(akBandsNode(band.view, "fst.band.summary-section.heading") != nil)
        #expect(akBandsNode(band.view, "fst.band.rank-history.loading") != nil)
        #expect(akBandsNode(band.view, "fst.band.best-songs.loading") != nil)
        #expect(akBandsNode(band.view, "fst.band.rank-history.2024-01-03") == nil)
        #expect(akBandsNode(band.view, "fst.band.song-row.fixture-pulse") == nil)
        await transport.release(history); await transport.release(songs)
        try await akJourneyAwait {
            akBandsNode(band.view, "fst.band.rank-history.2024-01-03") != nil
                && akBandsNode(band.view, "fst.band.song-row.fixture-pulse")?.role == "AXButton"
        }
        #expect(abs(scroll.contentView.bounds.origin.y - position.y) < 1)
    }

    @Test func warmBandRefreshRestartsOnReturnButSettledContentDoesNotReload() async throws {
        let transport = AKBandsTransport()
        let band = akBandsBand(akBandsContext(try await akBandsSession(transport)))
        let window = akJourneyWindow(band, size: CGSize(width: 900, height: 900))
        defer { window.close() }
        let detail = "/api/rankings/bands/Band_Duets"
        let songs = "\(detail)/fixture-team-1/songs"
        try await akJourneyAwait { akBandsNode(band.view, "fst.band.song-row.fixture-pulse") != nil }
        let reads = await transport.count(detail)
        let songReads = await transport.count(songs)
        await transport.hold(detail)
        defer { Task { await transport.release(detail) } }
        let refresh = Task { @MainActor in await band.refresh() }
        try await akBandsCount(transport, detail, atLeast: reads + 1)
        band.viewDidDisappear()
        await transport.release(detail)
        await refresh.value
        #expect(await transport.count(detail) == reads + 1)
        #expect(akBandsNode(band.view, "fst.band.song-row.fixture-pulse")?.role == "AXButton")
        band.viewWillAppear()
        try await akBandsCount(transport, songs, atLeast: songReads + 1)
        #expect(await transport.count(detail) == reads + 2)
        band.viewDidDisappear()
        band.viewWillAppear()
        await Task.yield()
        #expect(await transport.count(detail) == reads + 2)
    }

    @Test(arguments: ["detail", "history", "songs"])
    func interruptedBandReadRestartsOnlyOnReturn(_ stage: String) async throws {
        let transport = AKBandsTransport()
        let path = switch stage {
        case "history": "/api/rankings/bands/Band_Duets/fixture-team-1/history"
        case "songs": "/api/rankings/bands/Band_Duets/fixture-team-1/songs"
        default: "/api/rankings/bands/Band_Duets"
        }
        await transport.hold(path)
        defer { Task { await transport.release(path) } }
        let band = akBandsBand(akBandsContext(try await akBandsSession(transport)))
        let window = akJourneyWindow(band, size: CGSize(width: 900, height: 1400))
        defer { window.close() }
        try await akBandsCount(transport, path, atLeast: 1)
        let loading = switch stage {
        case "history": "fst.band.rank-history.loading"
        case "songs": "fst.band.best-songs.loading"
        default: "fst.band.loading"
        }
        #expect(akBandsNode(band.view, loading) != nil)
        band.viewDidDisappear()
        var budget = NativeHostedPollBudget(.seconds(3))
        while await transport.cancellations(path) == 0, !budget.isExhausted {
            try await budget.sleep(for: .milliseconds(20))
        }
        #expect(await transport.cancellations(path) > 0)
        band.viewWillAppear()
        try await akBandsCount(transport, path, atLeast: 2)
        await transport.release(path)
        try await akJourneyAwait {
            akBandsNode(band.view, "fst.band.summary-section.heading") != nil
                && akBandsNode(band.view, "fst.band.rank-history.2024-01-03") != nil
                && akBandsNode(band.view, "fst.band.song-row.fixture-pulse")?.role == "AXButton"
        }
        #expect(akBandsNode(band.view, loading) == nil)
    }

    @Test func bandDependentReadsPauseOnMismatchedProvenanceUntilTheirOwnRetry() async throws {
        let transport = AKBandsTransport()
        let history = "/api/rankings/bands/Band_Duets/fixture-team-1/history"
        let songs = "/api/rankings/bands/Band_Duets/fixture-team-1/songs"
        let session = try await akBandsSession(transport)
        let band = akBandsBand(akBandsContext(session))
        let window = akJourneyWindow(band, size: CGSize(width: 900, height: 1400))
        defer { window.close() }
        try await akJourneyAwait {
            akBandsNode(band.view, "fst.band.rank-history.2024-01-03") != nil
                && akBandsNode(band.view, "fst.band.song-row.fixture-pulse")?.role == "AXButton"
        }
        await transport.advance(8, pinning: false)
        _ = try await session.client().publication(force: true)
        await transport.responsePublication(history, 7); await transport.responsePublication(songs, 7)
        session.publicationId = 8
        session.publicationRevision += 1
        band.publicationDidChange()
        try await akJourneyAwait {
            akBandsNode(band.view, "fst.band.history.paused") != nil
                && akBandsNode(band.view, "fst.band.best-songs.paused") != nil
        }
        #expect(akBandsNode(band.view, "fst.band.summary-section.heading") != nil)
        #expect(akBandsNode(band.view, "fst.band.rank-history.2024-01-03") == nil)
        #expect(akBandsNode(band.view, "fst.band.song-row.fixture-pulse") == nil)
        #expect(akBandsText(band.view).contains { $0.contains("waiting for the current published scores") })
        #expect(try akBandsRetry(band.view, "fst.band.history.paused").isEnabled)
        #expect(try akBandsRetry(band.view, "fst.band.best-songs.paused").isEnabled)
        await transport.responsePublication(history, 8)
        try akJourneyPress(akBandsRetry(band.view, "fst.band.history.paused"))
        try await akJourneyAwait { akBandsNode(band.view, "fst.band.rank-history.2024-01-03") != nil }
        #expect(akBandsNode(band.view, "fst.band.best-songs.paused") != nil)
        await transport.responsePublication(songs, 8)
        try akJourneyPress(akBandsRetry(band.view, "fst.band.best-songs.paused"))
        try await akJourneyAwait { akBandsNode(band.view, "fst.band.song-row.fixture-pulse")?.role == "AXButton" }
        #expect(akBandsNode(band.view, "fst.band.worst-songs.paused") == nil)
    }

    @Test(arguments: [402, 1000])
    func selectedSongBandFooterJumpsThenOpensAtNativeWidths(width: Int) async throws {
        let session = try await akBandsSession(player: true)
        let song = try await akBandsSong(session)
        let navigator = AKStateNavigator()
        let board = AKSongBandLeaderboardViewController(context: akBandsContext(session, navigator: navigator, section: .leaderboards),
                                                         song: song, type: "Band_Duets", page: 1, focus: nil)
        let window = akJourneyWindow(board, size: CGSize(width: CGFloat(width), height: 800))
        defer { window.close() }
        try await akJourneyAwait { akBandsNode(board.view, "fst.song-band-leaderboard.spotlight-footer") != nil }
        let footer = try #require(qzNativeControl("fst.song-band-leaderboard.spotlight-footer", in: board.view) as? NSButton)
        #expect(footer.accessibilityLabel() == "Your band's rank, 29th. Jump to your band's position.")
        #expect(akBandsNode(board.view, "fst.song-band-leaderboard.page-info")?.value == "1 of 2")
        try akJourneyPress(footer)
        try await akJourneyAwait {
            board.table.rows.first?.rank == 26
                && footer.accessibilityLabel() == "Your band's rank, 29th. Open band."
        }
        #expect(board.table.rows.last?.rank == 29)
        #expect(akBandsNode(board.view, "fst.song-band-leaderboard.page-info")?.value == "2 of 2")
        try akJourneyPress(footer)
        guard case let .band(id, _, type, team) = navigator.pushed.last else { Issue.record("Footer did not open the band"); return }
        #expect(id == "fixture-band-fixture-player-1" && type == "Band_Duets" && team == "fixture-team-fixture-player-1")
    }

    @Test func anonymousSongBandHidesFooterAndTriosHasNoSelectedFooter() async throws {
        let session = try await akBandsSession()
        let song = try await akBandsSong(session)
        let anonymous = AKSongBandLeaderboardViewController(context: akBandsContext(session, section: .leaderboards),
                                                            song: song, type: "Band_Duets", page: 1, focus: nil)
        let window = akJourneyWindow(anonymous, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait {
            anonymous.table.rows.count == 25
                && akBandsNode(anonymous.view, "fst.song-band-leaderboard.row.fixture-team-1")?.role == "AXButton"
        }
        #expect(akBandsNode(anonymous.view, "fst.song-band-leaderboard.spotlight-footer") == nil)
        #expect(anonymous.table.rows.prefix(3).map(\.rank) == [1, 2, 3])
        #expect(akBandsNode(anonymous.view, "fst.song-band-leaderboard.row.fixture-team-1")?.name.contains("Band 1 Member A") == true)

        let selected = try await akBandsSession(player: true)
        let trios = AKSongBandLeaderboardViewController(context: akBandsContext(selected, section: .leaderboards),
                                                        song: try await akBandsSong(selected), type: "Band_Trios", page: 1, focus: nil)
        let triosWindow = akJourneyWindow(trios, size: CGSize(width: 900, height: 750))
        defer { triosWindow.close() }
        try await akJourneyAwait { akBandsNode(trios.view, "fst.song-band-leaderboard.empty") != nil }
        #expect(akBandsNode(trios.view, "fst.song-band-leaderboard.spotlight-footer") == nil)
        #expect(akBandsNode(trios.view, "fst.song-band-leaderboard.empty")?.name == "No ranked bands yet")

        let orbit = AKSongBandLeaderboardViewController(context: akBandsContext(session, section: .leaderboards),
                                                        song: try await akBandsSong(session, id: "fixture-orbit"), type: "Band_Duets", page: 1, focus: nil)
        let orbitWindow = akJourneyWindow(orbit, size: CGSize(width: 900, height: 750))
        defer { orbitWindow.close() }
        try await akJourneyAwait { akBandsNode(orbit.view, "fst.song-band-leaderboard.empty") != nil }
        #expect(akBandsNode(orbit.view, "fst.song-band-leaderboard.empty")?.name == "No ranked bands yet")
        #expect(orbit.table.rows.isEmpty)
    }

    @Test func songBandSwitchRetainsHeaderAndClearsStaleTotalsWhileTriosLoads() async throws {
        let transport = AKBandsTransport()
        let path = "/api/leaderboard/fixture-pulse/bands/Band_Trios"
        await transport.hold(path)
        defer { Task { await transport.release(path) } }
        let session = try await akBandsSession(transport)
        let board = AKSongBandLeaderboardViewController(context: akBandsContext(session, section: .leaderboards),
                                                        song: try await akBandsSong(session), type: "Band_Duets", page: 1, focus: nil)
        let window = akJourneyWindow(board, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait {
            board.table.rows.count == 25 && akBandsNode(board.view, "fst.song-band-leaderboard.row.fixture-team-1")?.role == "AXButton"
        }
        let command = try #require(board.pageMenus.bandSize)
        command.select(.trios)
        try await akBandsCount(transport, path, atLeast: 1)
        #expect(akBandsNode(board.view, "fst.song-band-leaderboard.header")?.name == "Fixture Pulse")
        #expect(akBandsNode(board.view, "fst.song-band-leaderboard.header")?.value == "Synthetic Quartet · Trios")
        #expect(akBandsText(board.view).contains("Synthetic Quartet") && akBandsText(board.view).contains("Trios"))
        #expect(akBandsNode(board.view, "fst.song-band-leaderboard.loading")?.name == "Loading band scores")
        #expect(!akBandsText(board.view).contains { $0.contains("29 entries") || $0.contains("0 entries") })
        #expect(board.table.rows.isEmpty)
        await transport.release(path)
        try await akJourneyAwait { akBandsNode(board.view, "fst.song-band-leaderboard.empty") != nil }
        #expect(akBandsNode(board.view, "fst.song-band-leaderboard.empty")?.name == "No ranked bands yet")
        #expect(board.pageMenus.bandSize?.selected == .trios)
        #expect(akBandsNode(board.view, "fst.song-band-leaderboard.header")?.value == "Synthetic Quartet · Trios")
        #expect(akBandsText(board.view).contains("Trios") && !akBandsText(board.view).contains { $0.contains("0 entries") })
    }

    @Test(arguments: [402, 1000])
    func songBandPreviewsKeepNativeSelectedEmptyAndReadingOrder(width: Int) async throws {
        let session = try await akBandsSession(player: true)
        let page = AKSongDetailPage(song: try await akBandsSong(session), context: akBandsContext(session, section: .songs))
        let window = akJourneyWindow(page, size: CGSize(width: CGFloat(width), height: 1400))
        defer { window.close() }
        try await akJourneyAwait {
            akBandsNode(page.view, "fst.song-detail.band-selected.Band_Duets") != nil
                && qzNativeControl("fst.song-detail.band-empty.Band_Trios", in: page.view) != nil
                && qzNativeControl("fst.song-detail.band-empty.Band_Quad", in: page.view) != nil
        }
        let selected = try #require(akBandsNode(page.view, "fst.song-detail.band-selected.Band_Duets"))
        #expect(selected.role == "AXButton" && selected.name.contains("29"))
        #expect(selected.enabled && selected.selected)
        let selectedControl = try #require(qzNativeControl(selected.id, in: page.view) as? NSButton)
        #expect(selected.name.contains("accuracy"))
        #expect(selectedControl.accessibilityHelp() == "Jumps to your band's position in the full leaderboard")
        let top = try #require(qzNativeControl("fst.song-detail.band-row.Band_Duets.0", in: page.view) as? NSButton)
        #expect(top.accessibilityHelp()?.contains("full combo") == true)
        #expect(akJourneyAX(page.view).contains { $0.name.contains("When Trios scores are submitted") })
        #expect(akJourneyAX(page.view).contains { $0.name.contains("When Quads scores are submitted") })
        #expect(akBandsText(page.view).contains { $0.contains("When Trios scores are submitted") })
        let ids = ["fst.song-detail.band-header.Band_Duets", "fst.song-detail.band-header.Band_Trios", "fst.song-detail.band-header.Band_Quad"]
        let order = try ids.map { try akBandsIndex(page.view, $0) }
        #expect(order == order.sorted())
        #expect(akJourneyNamedControls(akJourneyAX(page.view)).isEmpty)
        let frames = try ["Band_Duets", "Band_Trios", "Band_Quad"].map { band in
            let view = try #require(qzNativeControl("fst.song-detail.band.\(band)", in: page.view))
            return view.convert(view.bounds, to: page.view)
        }
        #expect(frames.allSatisfy { $0.width > 0 && $0.height > 0 })
        if width == 402 {
            #expect(abs(frames[0].minX - frames[1].minX) < 1 && abs(frames[1].minX - frames[2].minX) < 1)
            #expect(frames[0].minY >= frames[1].maxY && frames[1].minY >= frames[2].maxY)
        } else {
            #expect(abs(frames[0].width - frames[1].width) < 1 && abs(frames[1].width - frames[2].width) < 1)
        }
    }

    @Test func bandDetailReflectsItsAvailableExperimentalSettingWithoutMutatingDefaults() async throws {
        let band = akBandsBand(akBandsContext(try await akBandsSession()))
        let window = akJourneyWindow(band, size: CGSize(width: 900, height: 1200))
        defer { window.close() }
        try await akJourneyAwait { akBandsNode(band.view, "fst.band.statistics-section") != nil }
        let enabled = UserDefaults.standard.bool(forKey: ExperimentalRanks.storageKey)
        #expect(band.pageMenus.experimentalRanks == enabled)
        #expect(akBandsNode(band.view, "fst.band.stat.statistics.total-score-rank") != nil)
        for name in ["adjusted-rank", "weighted-rank", "fc-rate-rank"] {
            #expect((akBandsNode(band.view, "fst.band.stat.statistics.\(name)") != nil) == enabled)
        }
    }

    @Test func songBandTrailingPaneRetainsTheNativeBandSelectorAndHeader() async throws {
        let session = try await akBandsSession()
        let board = AKSongBandLeaderboardViewController(context: akBandsContext(session, section: .songs, surface: .trailingPane),
                                                        song: try await akBandsSong(session), type: "Band_Duets", page: 1, focus: nil)
        let window = akJourneyWindow(board, size: CGSize(width: 520, height: 900))
        defer { window.close() }
        try await akJourneyAwait {
            board.table.rows.count == 25 && akBandsNode(board.view, "fst.song-band-leaderboard.row.fixture-team-1")?.role == "AXButton"
        }
        #expect(board.pageMenus.bandSize?.selected == .duets)
        #expect(akBandsNode(board.view, "fst.song-band-leaderboard.board-title")?.name.hasPrefix("Duos") == true)
        #expect(!akJourneyAX(board.view).contains { $0.name.contains("Fixture Pulse") })
        #expect(akBandsText(board.view).contains("Duos"))
        #expect(board.table.rows.first?.rank == 1)
    }

    @Test func nativeSongBandRowsReadInRankOrderAndShareTheTable() async throws {
        let session = try await akBandsSession()
        let board = AKSongBandLeaderboardViewController(context: akBandsContext(session, section: .songs),
                                                        song: try await akBandsSong(session), type: "Band_Duets", page: 1, focus: nil)
        let window = akJourneyWindow(board, size: CGSize(width: 402, height: 900))
        defer { window.close() }
        try await akJourneyAwait {
            board.table.rows.count == 25 && akBandsNode(board.view, "fst.song-band-leaderboard.row.fixture-team-3") != nil
        }
        let ids = ["fixture-team-1", "fixture-team-2", "fixture-team-3"].map { "fst.song-band-leaderboard.row.\($0)" }
        let indices = try ids.map { try akBandsIndex(board.view, $0) }
        #expect(indices == indices.sorted())
        let rows = try ids.map { try #require(qzNativeControl($0, in: board.view)) }
        #expect(rows.allSatisfy { akBandsDescends($0, from: board.table) && $0.bounds.height >= 48 && $0.accessibilityRole() == .button })
        #expect(rows.allSatisfy { abs($0.bounds.width - rows[0].bounds.width) < 1 })
        let frames = rows.map { $0.convert($0.bounds, to: board.table) }
        for (upper, lower) in zip(frames, frames.dropFirst()) {
            #expect(min(abs(upper.maxY - lower.minY), abs(lower.maxY - upper.minY)) <= 2.5)
        }
    }

    @Test func songBandPreviewHeldThenFailedExposesLoadingAndRetry() async throws {
        let transport = AKBandsTransport()
        let path = "/api/leaderboard/fixture-pulse/bands/all"
        await transport.hold(path)
        await transport.fail(path)
        defer { Task { await transport.release(path) } }
        let session = try await akBandsSession(transport)
        let page = AKSongDetailPage(song: try await akBandsSong(session), context: akBandsContext(session, section: .songs))
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 1400))
        defer { window.close() }
        try await akBandsCount(transport, path, atLeast: 1)
        #expect(akBandsNode(page.view, "fst.song-detail.loading")?.name == "Loading Fixture Pulse")
        await transport.release(path)
        try await akJourneyAwait { akBandsNode(page.view, "fst.song-detail.band-error.Band_Duets") != nil }
        for type in BandType.allCases {
            let id = "fst.song-detail.band-error.\(type.rawValue)"
            #expect(akBandsNode(page.view, id)?.name == "Scores unavailable")
            #expect(try akBandsRetry(page.view, id).isEnabled)
        }
        await transport.recover(path)
        let retry = try akBandsRetry(page.view, "fst.song-detail.band-error.Band_Duets")
        try akJourneyPress(retry)
        try await akJourneyAwait { akBandsNode(page.view, "fst.song-detail.band-row.Band_Duets.0") != nil }
        #expect(akBandsNode(page.view, "fst.song-detail.band-error.Band_Duets") == nil)
    }

    @Test func profileBandHeadingTotalsAndOverallLinkSurviveEmptyAndFailure() async throws {
        let transport = AKBandsTransport()
        let path = "/api/player/fixture-player-1/bands"
        await transport.fail(path)
        let session = try await akBandsSession(transport)
        let navigator = AKStateNavigator()
        let context = akBandsContext(session, navigator: navigator)
        let profile = AKPlayerProfileController(context: context, accountId: "fixture-player-1", displayName: "Fixture Player 1")
        let window = akJourneyWindow(profile, size: CGSize(width: 900, height: 1400))
        defer { window.close() }
        try await akJourneyAwait { akBandsNode(profile.view, "fst.player.bands.error") != nil }
        #expect(akBandsNode(profile.view, "fst.player.bands.heading")?.name == "Fixture Player 1's Bands")
        #expect(akBandsNode(profile.view, "fst.player.bands-link")?.name == "View All")
        #expect(try akBandsRetry(profile.view, "fst.player.bands.error").isEnabled)
        let overall = try #require(qzNativeControl("fst.player.bands-link", in: profile.view) as? NSButton)
        #expect(overall.accessibilityPerformPress())
        #expect(navigator.pushed.last == .playerBands(accountId: "fixture-player-1", displayName: "Fixture Player 1"))
        await transport.recover(path)
        try akJourneyPress(akBandsRetry(profile.view, "fst.player.bands.error"))
        try await akJourneyAwait { akBandsNode(profile.view, "fst.player.bands.view-all.duos") != nil }
        #expect(akBandsNode(profile.view, "fst.player.bands.view-all.duos")?.name == "View All Bands (18), Duos")
        #expect(akBandsNode(profile.view, "fst.player.bands.view-all.trios")?.name == "View All Bands (8), Trios")
        #expect(akBandsNode(profile.view, "fst.player.bands.view-all.quads") == nil)

        let empty = AKPlayerProfileController(context: context, accountId: "fixture-player-2", displayName: "Fixture Player 2")
        let emptyWindow = akJourneyWindow(empty, size: CGSize(width: 900, height: 1400))
        defer { emptyWindow.close() }
        try await akJourneyAwait { akBandsNode(empty.view, "fst.player.bands.empty.quads") != nil }
        #expect(akBandsNode(empty.view, "fst.player.bands-link")?.role == "AXButton")
        #expect(akBandsNode(empty.view, "fst.player.bands.heading")?.name == "Fixture Player 2's Bands")
        for group in ["duos", "trios", "quads"] {
            #expect(akBandsNode(empty.view, "fst.player.bands.empty.\(group)")?.name == "No Bands Yet, Band lineups will appear here once this player posts band scores.")
            #expect(akBandsNode(empty.view, "fst.player.bands.view-all.\(group)") == nil)
        }
    }
}
#endif
