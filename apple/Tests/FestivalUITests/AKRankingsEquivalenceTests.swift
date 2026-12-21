#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import QuartzCore
import Testing
@testable import FestivalUI

// MARK: - Ranking fixture

/// Records real loopback requests, with explicit fixture-only ranking and spotlight gates.
private actor AKRankingsEquivalenceTransport: HTTPTransport {
    private struct Gate {
        var released = false
        var continuation: CheckedContinuation<Void, Never>?
    }

    private let upstream = URLSessionHTTPTransport()
    private var requests: [String: [String]] = [:]
    private var held: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var gates: [String: [Int: Gate]] = [:]
    private var cancellations: [String: [Int: Bool]] = [:]
    private var failures: Set<String> = []
    private var failedRequests: [String: Set<Int>] = [:]
    private var empty = false
    private var totals: [String: Int] = [:]
    private var publication: Int?
    private var removedSong: String?

    func hold(_ path: String) { if held[path] == nil { held[path] = [] } }
    func release(_ path: String) {
        for continuation in held.removeValue(forKey: path) ?? [] { continuation.resume() }
    }
    func hold(_ path: String, at request: Int) { gates[path, default: [:]][request] = Gate() }
    func release(_ path: String, at request: Int) {
        guard var gate = gates[path]?[request] else { return }
        gate.released = true
        gate.continuation?.resume()
        gate.continuation = nil
        gates[path]?[request] = gate
    }
    func fail(_ path: String) { failures.insert(path) }
    func fail(_ path: String, at request: Int) { failedRequests[path, default: []].insert(request) }
    func recover(_ path: String) { failures.remove(path) }
    func setEmpty(_ value: Bool) { empty = value }
    func setTotal(_ total: Int, for path: String) { totals[path] = total }
    func setPublication(_ value: Int, removing song: String? = nil) { publication = value; removedSong = song }
    func count(_ path: String) -> Int { requests[path, default: []].count }
    func metrics(_ path: String) -> [String] { requests[path, default: []] }
    func cancelled(_ path: String, at request: Int) -> Bool? { cancellations[path]?[request] }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true else {
            throw FestivalAPIError.forbiddenRequestHeader
        }
        let path = url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let metric = query.first { $0.name == "rankBy" }?.value ?? ""
        requests[path, default: []].append(metric)
        let occurrence = requests[path, default: []].count
        if held[path] != nil {
            await withCheckedContinuation { held[path, default: []].append($0) }
        }
        if let gate = gates[path]?[occurrence], !gate.released {
            await withCheckedContinuation { gates[path]?[occurrence]?.continuation = $0 }
        }
        cancellations[path, default: [:]][occurrence] = Task.isCancelled
        if failures.contains(path) || failedRequests[path]?.contains(occurrence) == true { throw FestivalAPIError.httpStatus(500) }
        if path == "/api/publication", let publication {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(publication),"publishedScrapeId":\(publication + 35),
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        func response(_ result: HTTPResult, body: [String: Any]? = nil) throws -> HTTPResult {
            var headers: [String: String] = [:]
            for name in ["ETag", "Retry-After", "X-FST-Public-Read-Freeze-Reason", "X-FST-Publication-Id"] {
                if let value = result.header(name) { headers[name] = value }
            }
            if let publication, headers["X-FST-Publication-Id"] != nil { headers["X-FST-Publication-Id"] = "\(publication)" }
            return HTTPResult(status: result.status, data: try body.map { try JSONSerialization.data(withJSONObject: $0) } ?? result.data,
                              headers: headers)
        }
        if path == "/api/rankings/Solo_Guitar/fixture-rank-27" {
            var forwarded = request
            forwarded.url = url.deletingLastPathComponent().appendingPathComponent("fixture-player-2")
            if publication != nil { forwarded.setValue(nil, forHTTPHeaderField: "X-FST-Publication-Id") }
            let result = try await upstream.send(forwarded)
            guard result.status == 200, var body = try JSONSerialization.jsonObject(with: result.data) as? [String: Any] else {
                return try response(result)
            }
            body["accountId"] = "fixture-rank-27"
            body["displayName"] = "Fixture Rank 27"
            for key in ["adjustedSkillRank", "weightedRank", "fcRateRank", "totalScoreRank", "maxScorePercentRank", "bestRank"] {
                body[key] = 27
            }
            body["avgRank"] = 27
            return try response(result, body: body)
        }
        let board = path == "/api/rankings/Solo_Guitar"
        let band = path == "/api/rankings/bands/Band_Duets"
        let page = query.first { $0.name == "page" }?.value.flatMap(Int.init) ?? 1
        var forwarded = request
        if publication != nil { forwarded.setValue(nil, forHTTPHeaderField: "X-FST-Publication-Id") }
        if (board || band && !query.contains(where: { $0.name == "teamKey" })), page > 1,
           var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = query.map { $0.name == "page" ? URLQueryItem(name: "page", value: "1") : $0 }
            forwarded.url = components.url
        }
        let result = try await upstream.send(forwarded)
        if path == "/api/songs", let removedSong, result.status == 200,
           var body = try JSONSerialization.jsonObject(with: result.data) as? [String: Any],
           let songs = body["songs"] as? [[String: Any]] {
            let remaining = songs.filter { $0["songId"] as? String != removedSong }
            body["songs"] = remaining
            body["count"] = remaining.count
            return try response(result, body: body)
        }
        guard result.status == 200, (board || band),
              var body = try JSONSerialization.jsonObject(with: result.data) as? [String: Any] else { return try response(result) }
        if empty {
            body["entries"] = []
            body[board ? "totalAccounts" : "totalTeams"] = 0
        } else if board {
            body["totalAccounts"] = 51
            body["page"] = page
            if page > 1, let entries = body["entries"] as? [[String: Any]], let template = entries.first {
                let count = query.contains(where: { $0.name == "pageSize" && $0.value == "25" }) ? 25 : 3
                body["entries"] = (0..<count).map { index -> [String: Any] in
                    var row = index < entries.count ? entries[index] : template
                    let rank = (page - 1) * 25 + index + 1
                    row["accountId"] = rank == 27 ? "fixture-rank-27" : "fixture-rank-\(rank)"
                    row["displayName"] = "Fixture Rank \(rank)"
                    for key in ["adjustedSkillRank", "weightedRank", "fcRateRank", "totalScoreRank", "maxScorePercentRank", "bestRank"] {
                        row[key] = rank
                    }
                    row["avgRank"] = rank
                    return row
                }
            }
        } else if band, !query.contains(where: { $0.name == "teamKey" }) {
            body["totalTeams"] = 51
            if query.contains(where: { $0.name == "pageSize" && $0.value == "25" }),
               let entries = body["entries"] as? [[String: Any]], let template = entries.first {
                body["entries"] = (0..<25).map { index -> [String: Any] in
                    var row = index < entries.count ? entries[index] : template
                    let rank = (page - 1) * 25 + index + 1
                    row["bandId"] = "fixture-band-\(rank)"
                    row["teamKey"] = "fixture-team-\(rank)"
                    row["teamMembers"] = ["A", "B"].map { suffix in
                        ["accountId": "fixture-band-\(rank)-\(suffix.lowercased())", "displayName": "Band \(rank) Member \(suffix)"]
                    }
                    for key in ["adjustedSkillRank", "weightedRank", "fcRateRank", "totalScoreRank", "bestRank"] { row[key] = rank }
                    return row
                }
            }
            body["page"] = page
        }
        if !empty, (board || band && !query.contains(where: { $0.name == "teamKey" })), let total = totals[path] {
            body[board ? "totalAccounts" : "totalTeams"] = total
            if let entries = body["entries"] as? [[String: Any]] { body["entries"] = Array(entries.prefix(total)) }
        }
        return try response(result, body: body)
    }
}

/// Builds an isolated selected identity and routes real service reads through the local fixture.
@MainActor
private func akRankingsEquivalenceContext(_ transport: AKRankingsEquivalenceTransport, account: String? = nil,
                                          navigator: (any AKNavigating)? = nil) async throws -> AKContext {
    let origin = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: origin, transport: transport)
    let storage = try #require(UserDefaults(suiteName: "fst.tests.ak-rankings-equivalence.\(UUID())"))
    let identity = try account.map {
        try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: $0, displayName: "Fixture Rank 27"))
    }
    return AKContext(model: MacAppModel(session: FestivalSession(factory: { client }, selectionStorage: storage,
                                                                  debugSelectedPlayer: identity), storage: nil),
                     navigator: navigator, section: .leaderboards)
}

/// Finds a real realized native view without substituting a test-only accessibility tree.
@MainActor
private func akRankingsEquivalenceFind(_ root: NSView, _ identifier: String) -> NSView? {
    if root.accessibilityIdentifier() == identifier { return root }
    return root.subviews.lazy.compactMap { akRankingsEquivalenceFind($0, identifier) }.first
}

/// Collects native text, including status copy beneath a real controller.
@MainActor
private func akRankingsEquivalenceText(_ root: NSView) -> [String] {
    let own = (root as? NSTextField).map { [$0.stringValue] } ?? []
    return own + root.subviews.flatMap(akRankingsEquivalenceText)
}

/// Waits for an actual transport observation without a fixed delay.
@MainActor
private func akRankingsEquivalenceWait(_ transport: AKRankingsEquivalenceTransport, _ path: String, _ count: Int) async throws {
    var budget = NativeHostedPollBudget(.seconds(12))
    while await transport.count(path) < count, !budget.isExhausted { try await budget.sleep(for: .milliseconds(40)) }
    #expect(await transport.count(path) >= count)
}

/// Waits for the old held request to resume and record whether its actual task was cancelled.
@MainActor
private func akRankingsEquivalenceCancelled(_ transport: AKRankingsEquivalenceTransport, _ path: String, _ occurrence: Int) async throws {
    var budget = NativeHostedPollBudget(.seconds(12))
    while await transport.cancelled(path, at: occurrence) == nil, !budget.isExhausted {
        try await budget.sleep(for: .milliseconds(40))
    }
    #expect(await transport.cancelled(path, at: occurrence) == true)
}

enum AKRankingsLifecycleKind: String, CaseIterable {
    case full, band, solo, songBand, history

    var path: String {
        switch self {
        case .full: "/api/rankings/Solo_Guitar"
        case .band: "/api/rankings/bands/Band_Duets"
        case .solo: "/api/leaderboard/fixture-pulse/Solo_Guitar"
        case .songBand: "/api/leaderboard/fixture-pulse/bands/Band_Duets"
        case .history: "/api/player/fixture-player-1/history"
        }
    }

    var prefix: String {
        switch self {
        case .full: "fst.full-rankings"
        case .band: "fst.band-rankings"
        case .solo: "fst.song-leaderboard"
        case .songBand: "fst.song-band-leaderboard"
        case .history: "fst.history"
        }
    }

    var songScoped: Bool { self == .solo || self == .songBand || self == .history }

    @MainActor
    func board(_ context: AKContext) async throws -> AKRankingsPage {
        switch self {
        case .full:
            return AKFullRankingsViewController(context: context, instrument: .lead, metric: "totalscore", page: 1, focus: false)
        case .band:
            return AKBandRankingsViewController(context: context, type: BandType.duets.rawValue, metric: "totalscore", page: 1)
        case .solo, .songBand, .history:
            let song = try #require(try await context.session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
            switch self {
            case .solo: return AKSongLeaderboardViewController(context: context, song: song, instrument: .lead, page: 1, focus: false)
            case .songBand: return AKSongBandLeaderboardViewController(context: context, song: song, type: BandType.duets.rawValue, page: 1, focus: nil)
            default: return AKPlayerHistoryViewController(context: context, song: song, instrument: .lead)
            }
        }
    }
}

/// Activates a custom native button that must report its accessibility action's success.
@MainActor
private func akRankingsEquivalencePress(_ root: NSView, _ identifier: String) throws {
    let control = try #require(akRankingsEquivalenceFind(root, identifier) as? NSButton)
    #expect(control.accessibilityPerformPress())
}

/// Returns a view's real frame in the same top-left coordinates as native AX geometry.
@MainActor
func akRankingsEquivalenceFrame(_ view: NSView, in host: NSView) -> CGRect {
    let frame = view.convert(view.bounds, to: host)
    return host.isFlipped ? frame : CGRect(x: frame.minX, y: host.bounds.height - frame.maxY,
                                           width: frame.width, height: frame.height)
}

/// Material switches exercised without changing application or system settings.
enum AKRankingsEquivalenceSurface: String, CaseIterable {
    case standard, systemTransparency, systemContrast, lessTransparency, moreContrast

    var settings: (systemTransparency: Bool, systemContrast: Bool, lessTransparency: Bool, moreContrast: Bool) {
        (self == .systemTransparency, self == .systemContrast, self == .lessTransparency, self == .moreContrast)
    }

    var opaque: Bool { self != .standard }
}

/// Converts a native AX screen frame to the same top-left coordinates as the host's bitmap.
@MainActor
func akRankingsEquivalenceAXFrame(_ node: AKJourneyAXNode, in host: NSView) -> CGRect {
    guard let window = host.window else { return .zero }
    if !node.id.isEmpty, let element = akRankingsEquivalenceFind(host, node.id),
       let frame = nativeHostedAccessibilityFrame(of: element, in: host) { return frame }
    let frame = host.convert(window.convertFromScreen(node.frame), from: nil)
    return host.isFlipped ? frame : CGRect(x: frame.minX, y: host.bounds.height - frame.maxY,
                                           width: frame.width, height: frame.height)
}

/// Samples the same point on a pinned native row over two solid backdrops.
@MainActor
func akRankingsEquivalenceFooterDistance(_ board: AKRankingsPage, _ root: NSView, _ button: NSButton,
                                         _ surface: AKRankingsEquivalenceSurface) throws -> CGFloat {
    board.footerSurfaceSettings = { surface.settings }
    board.table.surfaceSettings = { surface.settings }
    func sample(_ backdrop: NSColor) throws -> NSColor {
        root.layer?.backgroundColor = backdrop.cgColor
        root.needsDisplay = true
        button.needsDisplay = true
        root.layoutSubtreeIfNeeded()
        let frame = akRankingsEquivalenceFrame(button, in: root)
        let bitmap = NSBitmapImageRep(cgImage: try nativeHostedImage(root))
        let xScale = CGFloat(bitmap.pixelsWide) / root.bounds.width
        let yScale = CGFloat(bitmap.pixelsHigh) / root.bounds.height
        return try #require(bitmap.colorAt(x: Int((frame.minX + 6) * xScale),
                                            y: Int(frame.midY * yScale))?.usingColorSpace(.sRGB))
    }
    let warm = try sample(NSColor(srgbRed: 0.85, green: 0.3, blue: 0.2, alpha: 1))
    let cool = try sample(NSColor(srgbRed: 0.2, green: 0.5, blue: 0.9, alpha: 1))
    return max(abs(warm.redComponent - cool.redComponent), abs(warm.greenComponent - cool.greenComponent),
               abs(warm.blueComponent - cool.blueComponent))
}

// MARK: - Native rankings equivalence

@MainActor
@Suite(.serialized)
struct AKRankingsEquivalenceTests {
    @Test func shellLeadViewAllThenPlayerProfileUsesRealDestinations() async throws {
        let (fixture, origin) = try await RivalsMockService.isolated(arguments: [])
        defer { fixture.terminate() }
        let session = try akJourneySession(origin: origin, account: ("fixture-player-1", "Fixture Player 1"))
        let model = MacAppModel(session: session, storage: nil, initial: .leaderboards)
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.setContentSize(NSSize(width: 1280, height: 820))
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        let viewAllID = "fst.leaderboards.card.Solo_Guitar.view-all"
        try await akJourneyAwait { akRankingsEquivalenceFind(root, viewAllID) is NSButton }
        let viewAll = try #require(akRankingsEquivalenceFind(root, viewAllID) as? NSButton)
        try #require(akJourneyReachableAX(root).contains { $0.id == viewAllID && $0.enabled })
        _ = try akJourneyBitmap(window, name: "edge-leaderboards-before", reachableOnly: true)
        try #require(viewAll.accessibilityPerformPress())
        try await akJourneyAwait {
            guard let table = akRankingsEquivalenceFind(root, "fst.full-rankings.rows") as? AKRankingTable else { return false }
            return table.rows.count == 3 && akJourneyReachableAX(table).filter {
                $0.id.hasPrefix("fst.rankings.row.") && $0.role == "AXButton"
            }.count == 3
        }
        let table = try #require(akRankingsEquivalenceFind(root, "fst.full-rankings.rows") as? AKRankingTable)
        #expect(table.rows.map(\.id) == ["fixture-player-1", "fixture-player-2", "fixture-rank-3"])
        #expect(table.rows.map(\.value) == ["89,000,000", "88,000,000", "87,000,000"])
        let boardAX = akJourneyReachableAX(table)
        #expect(boardAX.filter { $0.id.hasPrefix("fst.rankings.row.") }.map(\.id) ==
                ["fst.rankings.row.fixture-player-1", "fst.rankings.row.fixture-player-2", "fst.rankings.row.fixture-rank-3"])
        #expect(boardAX.contains { $0.id == "fst.rankings.row.fixture-player-2" && $0.role == "AXButton" && $0.enabled })
        _ = try akJourneyBitmap(window, name: "edge-leaderboards-full", reachableOnly: true)
        let player = try #require(akRankingsEquivalenceFind(table, "fst.rankings.row.fixture-player-2"))
        try #require(player.accessibilityPerformPress())
        try await akJourneyAwait {
            akRankingsEquivalenceFind(root, "fst.player.available") != nil &&
            akRankingsEquivalenceFind(root, "fst.player.overview") != nil
        }
        #expect(model.navigation.paths[.leaderboards]?.last == .player(accountId: "fixture-player-2", displayName: "Fixture Player 2"))
        #expect(session.selectedPlayer?.accountId == "fixture-player-1")
        #expect(akJourneyReachableAX(root).contains { $0.name.contains("Fixture Player 2") })
        _ = try akJourneyBitmap(window, name: "edge-full-rankings-profile", reachableOnly: true)
    }

    @Test func shellCompeteComboViewAllOpensItsRealBoard() async throws {
        let (fixture, origin) = try await RivalsMockService.isolated(arguments: [])
        defer { fixture.terminate() }
        let session = try akJourneySession(origin: origin, account: ("fixture-riv", "Fixture Riv"))
        let model = MacAppModel(session: session, storage: nil, initial: .compete)
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.setContentSize(NSSize(width: 1280, height: 820))
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        let viewAllID = "fst.compete.leaderboard-card.0f.view-all"
        try await akJourneyAwait { akRankingsEquivalenceFind(root, viewAllID) is NSButton }
        let viewAll = try #require(akRankingsEquivalenceFind(root, viewAllID) as? NSButton)
        try #require(akJourneyReachableAX(root).contains { $0.id == viewAllID && $0.enabled })
        _ = try akJourneyBitmap(window, name: "edge-compete-before", reachableOnly: true)
        try #require(viewAll.accessibilityPerformPress())
        try await akJourneyAwait {
            guard let table = akRankingsEquivalenceFind(root, "fst.full-rankings.rows") as? AKRankingTable else { return false }
            return table.rows.count == 3 && akJourneyReachableAX(table).filter {
                $0.id.hasPrefix("fst.rankings.row.") && $0.role == "AXButton"
            }.count == 3
        }
        let table = try #require(akRankingsEquivalenceFind(root, "fst.full-rankings.rows") as? AKRankingTable)
        #expect(table.rows.map(\.id) == ["fixture-player-1", "fixture-player-2", "fixture-rank-3"])
        #expect(table.rows.map(\.value) == ["178,000,000", "176,000,000", "174,000,000"])
        #expect(akJourneyReachableAX(root).contains {
            $0.id == "fst.full-rankings.title" && $0.name == "Lead + Bass + Drums + Tap Vocals Rankings"
        })
        #expect(akJourneyReachableAX(table).filter { $0.id.hasPrefix("fst.rankings.row.") }.map(\.id) ==
                ["fst.rankings.row.fixture-player-1", "fst.rankings.row.fixture-player-2", "fst.rankings.row.fixture-rank-3"])
        #expect(session.selectedPlayer?.accountId == "fixture-riv")
        _ = try akJourneyBitmap(window, name: "edge-compete-combined", reachableOnly: true)
    }

    @Test(arguments: AKRankingsLifecycleKind.allCases)
    func heldBoardReadCancelsOnDisappearanceAndOnlyResumesInterruptedContent(kind: AKRankingsLifecycleKind) async throws {
        let transport = AKRankingsEquivalenceTransport()
        await transport.setPublication(7)
        let context = try await akRankingsEquivalenceContext(transport, account: "fixture-player-1")
        _ = try await context.session.catalog()
        let board = try await kind.board(context)
        let path = kind.path
        await transport.hold(path, at: 1)
        await transport.fail(path, at: 1)
        await transport.hold(path, at: 2)
        defer { Task { await transport.release(path, at: 1); await transport.release(path, at: 2) } }
        let window = akJourneyWindow(board, size: CGSize(width: 700, height: 720))
        defer { window.close() }
        try await akRankingsEquivalenceWait(transport, path, 1)
        board.viewDidDisappear()
        #expect(board.table.rows.isEmpty)
        #expect(akRankingsEquivalenceFind(board.view, "\(kind.prefix).error") == nil)
        #expect(await transport.count(path) == 1)
        board.viewDidAppear()
        try await akRankingsEquivalenceWait(transport, path, 2)
        await transport.release(path, at: 1)
        try await akRankingsEquivalenceCancelled(transport, path, 1)
        #expect(board.table.rows.isEmpty)
        #expect(akRankingsEquivalenceFind(board.view, "\(kind.prefix).error") == nil)
        #expect(akRankingsEquivalenceFind(board.view, "\(kind.prefix).loading") != nil)
        await transport.release(path, at: 2)
        try await akJourneyAwait {
            board.view.layoutSubtreeIfNeeded()
            guard !board.table.rows.isEmpty,
                  let row = board.table.view(atColumn: 0, row: 0, makeIfNecessary: true) else { return false }
            return row.isAccessibilityElement() && row.accessibilityRole() == (kind == .history ? .staticText : .button)
        }
        let ids = board.table.rows.map(\.id)
        board.table.selectedIndex = min(1, ids.count - 1)
        board.view.layoutSubtreeIfNeeded()
        let selection = board.table.selectedIndex
        var viewport = board.scroll.contentView.bounds
        viewport.origin.y = 120
        board.scroll.contentView.scroll(to: board.scroll.contentView.constrainBoundsRect(viewport).origin)
        board.scroll.reflectScrolledClipView(board.scroll.contentView)
        let position = board.scroll.contentView.bounds.origin
        if ids.count >= 25 { #expect(position.y > 0) }
        board.viewDidDisappear()
        board.viewDidAppear()
        #expect(await transport.count(path) == 2)
        #expect(board.table.rows.map(\.id) == ids && board.table.selectedIndex == selection)
        #expect(board.scroll.contentView.bounds.origin == position)
        #expect(akRankingsEquivalenceFind(board.view, "\(kind.prefix).error") == nil)
    }

    @Test(arguments: AKRankingsLifecycleKind.allCases)
    func publicationChangedWhileHiddenRestartsOnlyIneligibleBoardContent(kind: AKRankingsLifecycleKind) async throws {
        let transport = AKRankingsEquivalenceTransport()
        await transport.setPublication(7)
        let context = try await akRankingsEquivalenceContext(transport, account: "fixture-player-1")
        _ = try await context.session.catalog()
        let board = try await kind.board(context)
        let window = akJourneyWindow(board, size: CGSize(width: 700, height: 720))
        defer { window.close() }
        let path = kind.path
        try await akJourneyAwait { !board.table.rows.isEmpty }
        let table = board.table
        let ids = table.rows.map(\.id)
        let reads = await transport.count(path)
        await transport.hold(path, at: reads + 1)
        defer { Task { await transport.release(path, at: reads + 1) } }
        board.viewDidDisappear()
        await transport.setPublication(8)
        if kind == .full || kind == .band { await transport.setTotal(52, for: path) }
        _ = try await context.session.refreshPublication()
        #expect(context.session.publicationId == 8 && context.session.publicationRevision == 1)
        #expect(await transport.count(path) == reads)
        #expect(board.table === table && table.rows.map(\.id) == ids)
        board.viewDidAppear()
        try await akRankingsEquivalenceWait(transport, path, reads + 1)
        if kind == .full || kind == .band {
            let count = try #require(akRankingsEquivalenceFind(board.view, "\(kind.prefix).ranked-count"))
            #expect(count.isHiddenOrHasHiddenAncestor)
            #expect(!akJourneyAX(board.view).contains { $0.id == "\(kind.prefix).ranked-count" })
        }
        await transport.release(path, at: reads + 1)
        try await akJourneyAwait {
            guard !board.table.rows.isEmpty, akRankingsEquivalenceFind(board.view, "\(kind.prefix).loading") == nil else { return false }
            // A quiet refresh can retain the old rows. Only the new total proves the replacement committed.
            guard kind == .full || kind == .band else { return true }
            return akRankingsEquivalenceFind(board.view, "\(kind.prefix).ranked-count")?.isHiddenOrHasHiddenAncestor == false
        }
        #expect(board.table === table && board.table.rows.map(\.id) == ids)
        #expect(await transport.count(path) == reads + 1)
        if kind == .full || kind == .band {
            let count = try #require(akRankingsEquivalenceFind(board.view, "\(kind.prefix).ranked-count") as? NSTextField)
            #expect(!count.isHiddenOrHasHiddenAncestor && count.stringValue == (kind == .full ? "52 ranked players" : "52 ranked bands"))
        }
    }

    @Test(arguments: [AKRankingsLifecycleKind.full, .solo])
    func publicationChangedDuringAnInterruptedReadRejectsTheOlderBoard(kind: AKRankingsLifecycleKind) async throws {
        let transport = AKRankingsEquivalenceTransport()
        await transport.setPublication(7)
        let context = try await akRankingsEquivalenceContext(transport)
        _ = try await context.session.catalog()
        let board = try await kind.board(context)
        let window = akJourneyWindow(board)
        defer { window.close() }
        let path = kind.path
        try await akJourneyAwait { !board.table.rows.isEmpty }
        let reads = await transport.count(path)
        await transport.hold(path, at: reads + 1)
        await transport.fail(path, at: reads + 1)
        await transport.hold(path, at: reads + 2)
        defer { Task { await transport.release(path, at: reads + 1); await transport.release(path, at: reads + 2) } }
        await board.refresh()
        try await akRankingsEquivalenceWait(transport, path, reads + 1)
        board.viewDidDisappear()
        await transport.setPublication(8)
        _ = try await context.session.refreshPublication()
        #expect(await transport.count(path) == reads + 1)
        board.viewDidAppear()
        try await akRankingsEquivalenceWait(transport, path, reads + 2)
        await transport.release(path, at: reads + 1)
        try await akRankingsEquivalenceCancelled(transport, path, reads + 1)
        #expect(board.table.rows.isEmpty)
        #expect(akRankingsEquivalenceFind(board.view, "\(kind.prefix).error") == nil)
        await transport.release(path, at: reads + 2)
        try await akJourneyAwait { !board.table.rows.isEmpty }
        #expect(await transport.count(path) == reads + 2)
    }

    @Test(arguments: [AKRankingsLifecycleKind.solo, .songBand, .history])
    func heldSongResolutionCancelsAndRejectsLateFailureOnReturn(kind: AKRankingsLifecycleKind) async throws {
        let transport = AKRankingsEquivalenceTransport()
        await transport.setPublication(7)
        let context = try await akRankingsEquivalenceContext(transport, account: "fixture-player-1")
        _ = try await context.session.catalog()
        let board = try await kind.board(context)
        let window = akJourneyWindow(board)
        defer { window.close() }
        try await akJourneyAwait { !board.table.rows.isEmpty }
        let path = "/api/songs"
        let boardPath = kind.path
        let songs = await transport.count(path)
        let reads = await transport.count(boardPath)
        await transport.hold(path, at: songs + 1)
        await transport.fail(path, at: songs + 1)
        await transport.hold(path, at: songs + 2)
        defer { Task { await transport.release(path, at: songs + 1); await transport.release(path, at: songs + 2) } }
        board.publicationDidChange()
        try await akRankingsEquivalenceWait(transport, path, songs + 1)
        #expect(board.table.rows.isEmpty && !board.songReady)
        let header = try #require(akRankingsEquivalenceFind(board.view, "\(kind.prefix).header") as? AKSongBoardHeader)
        #expect(!header.isEnabled)
        board.viewDidDisappear()
        // The shared catalogue releases its last waiter on a separate main-actor turn.
        try await akJourneyAwait { !context.session.isCatalogLoading }
        await transport.release(path, at: songs + 1)
        try await akRankingsEquivalenceCancelled(transport, path, songs + 1)
        #expect(akRankingsEquivalenceFind(board.view, "\(kind.prefix).resolution-error") == nil)
        #expect(await transport.count(boardPath) == reads)
        board.viewDidAppear()
        try await akRankingsEquivalenceWait(transport, path, songs + 2)
        #expect(!board.songReady && !header.isEnabled)
        #expect(await transport.count(boardPath) == reads)
        await transport.release(path, at: songs + 2)
        try await akJourneyAwait { board.songReady && !board.table.rows.isEmpty }
        #expect(header.isEnabled)
        #expect(await transport.count(boardPath) == reads + 1)
        #expect(akRankingsEquivalenceFind(board.view, "\(kind.prefix).resolution-error") == nil)
    }

    @Test func heldSpotlightCancelsIndependentlyAndSettledBoardKeepsItsPlace() async throws {
        let transport = AKRankingsEquivalenceTransport()
        let context = try await akRankingsEquivalenceContext(transport, account: "fixture-rank-27")
        _ = try await context.session.catalog()
        let path = "/api/rankings/Solo_Guitar/fixture-rank-27"
        let boardPath = "/api/rankings/Solo_Guitar"
        await transport.hold(path, at: 1)
        await transport.hold(path, at: 2)
        defer { Task { await transport.release(path, at: 1); await transport.release(path, at: 2) } }
        let board = AKFullRankingsViewController(context: context, instrument: .lead, metric: "totalscore", page: 1, focus: false)
        let window = akJourneyWindow(board)
        defer { window.close() }
        try await akRankingsEquivalenceWait(transport, path, 1)
        try await akJourneyAwait { !board.table.rows.isEmpty }
        let table = board.table
        let ids = table.rows.map(\.id)
        board.table.selectedIndex = 1
        let reads = await transport.count(boardPath)
        board.viewDidDisappear()
        await transport.release(path, at: 1)
        try await akRankingsEquivalenceCancelled(transport, path, 1)
        #expect(await transport.count(path) == 1 && board.table.rows.map(\.id) == ids)
        board.viewDidAppear()
        try await akRankingsEquivalenceWait(transport, path, 2)
        #expect(await transport.count(boardPath) == reads && board.table === table && table.selectedIndex == 1)
        await transport.release(path, at: 2)
        try await akJourneyAwait { akRankingsEquivalenceFind(board.view, "fst.full-rankings.spotlight-footer") != nil }
        #expect(await transport.count(boardPath) == reads && board.table.rows.map(\.id) == ids)
    }

    @Test(arguments: [AKRankingsLifecycleKind.full, .band])
    func rankedCountsAreMountedInReadingOrderAndHideDuringRefresh(kind: AKRankingsLifecycleKind) async throws {
        let transport = AKRankingsEquivalenceTransport()
        let context = try await akRankingsEquivalenceContext(transport)
        let path = kind.path
        let id = "\(kind.prefix).ranked-count"
        await transport.hold(path, at: 1)
        defer { Task { await transport.release(path, at: 1); await transport.release(path, at: 2) } }
        let board = try await kind.board(context)
        let window = akJourneyWindow(board, size: CGSize(width: 700, height: 720))
        defer { window.close() }
        try await akRankingsEquivalenceWait(transport, path, 1)
        let count = try #require(akRankingsEquivalenceFind(board.view, id) as? NSTextField)
        #expect(count.isHiddenOrHasHiddenAncestor && count.stringValue.isEmpty)
        #expect(!akJourneyAX(board.view).contains { $0.id == id })
        await transport.release(path, at: 1)
        let initial = kind == .full ? "51 ranked players" : "51 ranked bands"
        try await akJourneyAwait { !count.isHiddenOrHasHiddenAncestor && count.stringValue == initial && akBoardRowReady(board.table, 0) }
        board.view.layoutSubtreeIfNeeded()
        #expect(count.accessibilityRole() == .staticText && count.accessibilityLabel() == initial)
        #expect(count.maximumNumberOfLines == 0 && count.textColor == .labelColor)
        #expect(count.font?.pointSize == NSFont.preferredFont(forTextStyle: .subheadline).pointSize)
        #expect(akJourneyAX(board.view).filter { $0.id == id }.map(\.name) == [initial])
        let nodes = akJourneyAX(board.view)
        let title = try #require(nodes.firstIndex { $0.id == "\(kind.prefix).title" })
        let total = try #require(nodes.firstIndex { $0.id == id && $0.isElement && $0.role == "AXStaticText" })
        let first = try #require(board.table.rows.first?.identifier)
        let row = try #require(nodes.firstIndex { $0.id == first && $0.isElement })
        #expect(title < total && total < row)
        let frame = try #require(nativeHostedAccessibilityFrame(of: count, in: board.view))
        let heading = try #require(akRankingsEquivalenceFind(board.view, "\(kind.prefix).title"))
        let headingFrame = try #require(nativeHostedAccessibilityFrame(of: heading, in: board.view))
        #expect(frame.minY >= headingFrame.maxY && frame.width >= board.view.bounds.width - 34 && frame.height > 0)

        await transport.setTotal(1_234, for: path)
        await transport.hold(path, at: 2)
        await board.refresh()
        try await akRankingsEquivalenceWait(transport, path, 2)
        #expect(akRankingsEquivalenceFind(board.view, id) === count)
        #expect(count.isHiddenOrHasHiddenAncestor && count.stringValue.isEmpty)
        #expect(!akJourneyAX(board.view).contains { $0.id == id })
        await transport.release(path, at: 2)
        let updated = kind == .full ? RankingsCountText.rankedPlayers(1_234) : RankingsCountText.rankedBands(1_234)
        try await akJourneyAwait { !count.isHiddenOrHasHiddenAncestor && count.stringValue == updated }
        #expect(akJourneyAX(board.view).filter { $0.id == id }.map(\.name) == [updated])
    }

    @Test(arguments: [AKRankingsLifecycleKind.full, .band])
    func rankedCountsStayVisibleForEmptyButHideForFailureAndNewScope(kind: AKRankingsLifecycleKind) async throws {
        let transport = AKRankingsEquivalenceTransport()
        let context = try await akRankingsEquivalenceContext(transport)
        let path = kind.path
        let id = "\(kind.prefix).ranked-count"
        await transport.setTotal(1, for: path)
        let board = try await kind.board(context)
        let window = akJourneyWindow(board, size: CGSize(width: 700, height: 720))
        defer { window.close() }
        let count = try #require(akRankingsEquivalenceFind(board.view, id) as? NSTextField)
        let singular = kind == .full ? "1 ranked player" : "1 ranked band"
        try await akJourneyAwait { !count.isHiddenOrHasHiddenAncestor && count.stringValue == singular && board.table.rows.count == 1 }
        #expect(board.pager.isHidden)
        #expect(akJourneyAX(board.view).filter { $0.id == id }.map(\.name) == [singular])

        await transport.setTotal(0, for: path)
        await board.refresh()
        let empty = kind == .full ? "0 ranked players" : "0 ranked bands"
        try await akJourneyAwait { !count.isHiddenOrHasHiddenAncestor && count.stringValue == empty && board.table.rows.isEmpty
            && akRankingsEquivalenceFind(board.view, "\(kind.prefix).empty") != nil }
        #expect(akJourneyAX(board.view).filter { $0.id == id }.map(\.name) == [empty])
        #expect(board.pager.isHidden)

        await transport.fail(path)
        await board.refresh()
        try await akJourneyAwait { akRankingsEquivalenceFind(board.view, "\(kind.prefix).error") != nil }
        #expect(count.isHiddenOrHasHiddenAncestor && count.stringValue.isEmpty)
        #expect(!akJourneyAX(board.view).contains { $0.id == id })
        await transport.recover(path)
        await transport.setTotal(51, for: path)
        let retry = try #require(akRankingsEquivalenceFind(board.view, "fst.status.retry") as? NSButton)
        try akJourneyPress(retry)
        try await akJourneyAwait { !count.isHiddenOrHasHiddenAncestor && count.stringValue.hasPrefix("51 ") }
        #expect(akJourneyAX(board.view).filter { $0.id == id }.count == 1)

        let changedPath = kind == .full ? "/api/rankings/Solo_Bass" : "/api/rankings/bands/Band_Trios"
        await transport.hold(changedPath, at: 1)
        await transport.fail(changedPath)
        defer { Task { await transport.release(changedPath, at: 1) } }
        if kind == .full { board.pageMenus.instrument?.select(Instrument.bass.rawValue) }
        else { board.pageMenus.bandSize?.select(.trios) }
        try await akRankingsEquivalenceWait(transport, changedPath, 1)
        #expect(count.isHiddenOrHasHiddenAncestor && count.stringValue.isEmpty)
        #expect(!akJourneyAX(board.view).contains { $0.id == id })
        await transport.release(changedPath, at: 1)
        try await akJourneyAwait { akRankingsEquivalenceFind(board.view, "\(kind.prefix).error") != nil }
        #expect(count.isHiddenOrHasHiddenAncestor)
    }

    @Test func overviewLoadsInstrumentBandAndEmptyCards() async throws {
        let transport = AKRankingsEquivalenceTransport()
        let context = try await akRankingsEquivalenceContext(transport)
        let overview = AKLeaderboardsViewController(context: context)
        let window = akJourneyWindow(overview, size: CGSize(width: 1100, height: 760))
        defer { window.close() }
        let lead = "fst.leaderboards.instrument:Solo_Guitar.rows"
        let band = "fst.leaderboards.band:Band_Duets.rows"
        try await akJourneyAwait {
            (akRankingsEquivalenceFind(overview.view, lead) as? AKRankingTable)?.rows.count == 3
                && (akRankingsEquivalenceFind(overview.view, band) as? AKRankingTable)?.rows.count == 2
        }
        let leadTable = try #require(akRankingsEquivalenceFind(overview.view, lead) as? AKRankingTable)
        let bandTable = try #require(akRankingsEquivalenceFind(overview.view, band) as? AKRankingTable)
        #expect(leadTable.rows.map(\.name) == ["Fixture Player 1", "Fixture Player 2", "Fixture Rank 3"])
        #expect(bandTable.rows.map(\.name).first?.contains("Band 1 Member A") == true)
        #expect(bandTable.rows.map(\.name).last?.contains("Band 2 Member B") == true)
        let nodes = akJourneyAX(overview.view)
        #expect(nodes.contains { $0.id == "fst.leaderboards.card.Solo_Guitar.view-all" && $0.name.contains("(51)") })
        #expect(nodes.contains { $0.id == "fst.leaderboards.band-card.Band_Duets.view-all" })

        await transport.setEmpty(true)
        let empty = AKLeaderboardsViewController(context: try await akRankingsEquivalenceContext(transport))
        let emptyWindow = akJourneyWindow(empty, size: CGSize(width: 900, height: 760))
        defer { emptyWindow.close() }
        try await akJourneyAwait {
            akRankingsEquivalenceText(empty.view).contains("No ranked Lead players yet.")
                && akRankingsEquivalenceText(empty.view).contains("No ranked duos yet.")
        }
        let emptyLead = try #require(akRankingsEquivalenceFind(empty.view, lead) as? AKRankingTable)
        let emptyBand = try #require(akRankingsEquivalenceFind(empty.view, band) as? AKRankingTable)
        #expect(emptyLead.rows.isEmpty && emptyBand.rows.isEmpty)
        #expect(akRankingsEquivalenceText(empty.view).contains("No ranked Lead players yet."))
        #expect(akRankingsEquivalenceText(empty.view).contains("No ranked duos yet."))
        #expect(!akJourneyAX(empty.view).contains { $0.id == "fst.leaderboards.card.Solo_Guitar.view-all" })
    }

    @Test func overviewSpotlightUsesInlineFarUnrankedFailureAndLoadingStates() async throws {
        let transport = AKRankingsEquivalenceTransport()
        let inline = AKLeaderboardsViewController(context: try await akRankingsEquivalenceContext(transport, account: "fixture-player-2"))
        let inlineWindow = akJourneyWindow(inline)
        defer { inlineWindow.close() }
        let id = "fst.leaderboards.instrument:Solo_Guitar.rows"
        try await akJourneyAwait {
            guard let table = akRankingsEquivalenceFind(inline.view, id) as? AKRankingTable else { return false }
            return table.rows.count == 3 && akBoardRowReady(table, 0)
        }
        let table = try #require(akRankingsEquivalenceFind(inline.view, id) as? AKRankingTable)
        #expect(table.rows.filter(\.selected).map(\.id) == ["fixture-player-2"])
        #expect(await transport.count("/api/rankings/Solo_Guitar/fixture-player-2") == 0)
        #expect(akJourneyAX(inline.view).contains { $0.name.hasPrefix("Your rank, 2nd, Fixture Player 2") })

        let far = AKLeaderboardsViewController(context: try await akRankingsEquivalenceContext(transport, account: "fixture-rank-27"))
        let farWindow = akJourneyWindow(far)
        defer { farWindow.close() }
        try await akJourneyAwait { (akRankingsEquivalenceFind(far.view, id) as? AKRankingTable)?.rows.contains { $0.id == "fixture-rank-27" } == true }
        let farTable = try #require(akRankingsEquivalenceFind(far.view, id) as? AKRankingTable)
        #expect(farTable.rows.filter(\.selected).map(\.rank) == [27])
        #expect(akJourneyAX(far.view).contains { $0.name.hasPrefix("Your rank, 27th, Fixture Rank 27") })

        let unranked = AKLeaderboardsViewController(context: try await akRankingsEquivalenceContext(transport, account: "fixture-rank-unranked"))
        let unrankedWindow = akJourneyWindow(unranked)
        defer { unrankedWindow.close() }
        try await akJourneyAwait { akRankingsEquivalenceText(unranked.view).contains("Not yet ranked on Lead.") }
        #expect(akRankingsEquivalenceText(unranked.view).contains("Not yet ranked on Lead."))

        let failed = AKLeaderboardsViewController(context: try await akRankingsEquivalenceContext(transport, account: "fixture-rank-fail"))
        let failedWindow = akJourneyWindow(failed)
        defer { failedWindow.close() }
        try await akJourneyAwait { akRankingsEquivalenceText(failed.view).contains("The service is temporarily unavailable. Try again.") }
        let failedCard = try #require(akRankingsEquivalenceFind(failed.view, "fst.leaderboards.card.Solo_Guitar"))
        #expect((akRankingsEquivalenceFind(failedCard, id) as? AKRankingTable)?.rows.count == 3)
        #expect(akJourneyAX(failedCard).contains { $0.role == "AXButton" && $0.name == "Retry" })
    }

    @Test func overviewSpotlightLoadingIsNamedAndSettlesWhenTheReadIsReleased() async throws {
        let transport = AKRankingsEquivalenceTransport()
        let path = "/api/rankings/Solo_Guitar/fixture-rank-27"
        await transport.hold(path)
        defer { Task { await transport.release(path) } }
        let context = try await akRankingsEquivalenceContext(transport, account: "fixture-rank-27")
        let overview = AKLeaderboardsViewController(context: context)
        let window = akJourneyWindow(overview)
        defer { window.close() }
        try await akRankingsEquivalenceWait(transport, path, 1)
        let loading = try #require(akRankingsEquivalenceFind(overview.view, "fst.leaderboards.loading"))
        #expect(!loading.isHiddenOrHasHiddenAncestor && akRankingsEquivalenceText(loading).contains("Loading Leaderboards"))
        #expect(akJourneyAX(overview.view).contains { $0.id == "fst.leaderboards.loading" })
        await transport.release(path)
        try await akJourneyAwait { (akRankingsEquivalenceFind(overview.view, "fst.leaderboards.instrument:Solo_Guitar.rows") as? AKRankingTable)?.rows.count == 3 + 1 }
        #expect(akRankingsEquivalenceFind(overview.view, "fst.leaderboards.loading") == nil || loading.isHiddenOrHasHiddenAncestor)
    }

    @Test func fullBoardRowsOwnPagePagerAndDistinctJumpThroughAX() async throws {
        let transport = AKRankingsEquivalenceTransport()
        let navigator = AKStateNavigator()
        let context = try await akRankingsEquivalenceContext(transport, account: "fixture-rank-27", navigator: navigator)
        let path = "/api/rankings/Solo_Guitar/fixture-rank-27"
        await transport.hold(path)
        defer { Task { await transport.release(path) } }
        let board = AKFullRankingsViewController(context: context, instrument: .lead, metric: "totalscore", page: 1, focus: false)
        let window = akJourneyWindow(board, size: CGSize(width: 402, height: 700))
        defer { window.close() }
        let footer = "fst.full-rankings.spotlight-footer"
        try await akJourneyAwait { akRankingsEquivalenceFind(board.view, "\(footer).loading") != nil }
        board.view.layoutSubtreeIfNeeded()
        let loading = try #require(akRankingsEquivalenceFind(board.view, "\(footer).loading"))
        let placeholder = try #require(loading.superview)
        let loadingHeight = placeholder.bounds.height
        #expect(loadingHeight >= 48 && akRankingsEquivalenceText(placeholder).contains("Loading your rank…"))
        await transport.release(path)
        try await akJourneyAwait {
            board.table.rows.count == 3 && akRankingsEquivalenceFind(board.view, footer) != nil && akBoardRowReady(board.table, 0)
        }
        #expect(board.table.rows.map(\.name) == ["Fixture Player 1", "Fixture Player 2", "Fixture Rank 3"])
        #expect(board.title == "Lead Rankings" && !board.pager.isHidden)
        let button = try #require(akRankingsEquivalenceFind(board.view, footer) as? NSButton)
        #expect(abs(button.alignmentRect(forFrame: button.frame).height - loadingHeight) <= 1)
        #expect(button.accessibilityRole() == .button && button.accessibilityLabel() == "Your rank, 27th. Jump to your position.")
        #expect(akJourneyAX(board.view).filter { $0.id == footer }.count == 1)
        #expect(!akJourneyAX(board.view).contains { $0.id.hasPrefix("fst.rankings.footer-row.") && $0.role == "AXButton" })
        try akJourneyPress(button)
        try await akJourneyAwait {
            board.table.rows.count == 25 && board.table.rows[1].id == "fixture-rank-27" && akBoardRowReady(board.table, 1)
        }
        #expect(button === akRankingsEquivalenceFind(board.view, footer))
        #expect(button.accessibilityLabel() == "Your rank, 27th. Open your statistics.")
        #expect(board.table.rows.filter(\.selected).map(\.rank) == [27])
        #expect(akRankingsEquivalenceFind(board.pager, "fst.full-rankings.page-info")?.accessibilityValue() as? String == "2 of 3")
        try akJourneyPress(button)
        #expect(navigator.pushed == [.statistics])
        let nodes = akJourneyAX(board.view)
        let heading = try #require(nodes.firstIndex { $0.id == "fst.full-rankings.title" })
        let rows = nodes.indices.filter { nodes[$0].id.hasPrefix("fst.rankings.row.") }
        let own = try #require(nodes.firstIndex { $0.id == "fst.rankings.row.fixture-rank-27" && $0.isElement })
        let pinned = try #require(nodes.firstIndex { $0.id == footer })
        let pager = try #require(nodes.firstIndex { $0.id == "fst.full-rankings.page-first" })
        #expect(nodes[heading].role == "AXHeading")
        #expect(!rows.isEmpty && rows.contains(own))
        #expect(rows.allSatisfy { $0 > heading && $0 < pinned } && pinned < pager)
        #expect(nodes[own].role == "AXButton" && nodes[own].enabled && nodes[own].name.hasPrefix("Your rank, 27th, Fixture Rank 27"))
        #expect(nodes[own].name == board.table.rows.first { $0.id == "fixture-rank-27" }?.accessibilityLabel)
        #expect(!nodes.contains { $0.isElement && ["chevron.forward", "Forward"].contains($0.name) })
        #expect(!nodes.contains { $0.role == "AXSeparator" || $0.name.localizedCaseInsensitiveContains("separator") })
    }

    @Test func leavingBeforeTheSelectedRankRevealPreservesTheReadingPosition() async throws {
        let context = try await akRankingsEquivalenceContext(AKRankingsEquivalenceTransport())
        let page = AKRankingsPage(context: context, identifier: "fst.full-rankings.rows", title: "Lead Rankings",
                                  reduceMotion: { false })
        let window = akJourneyWindow(page, size: CGSize(width: 460, height: 300))
        defer { window.close() }
        page.table.setRows((0..<25).map { index in
            AKRankingRow(id: "player-\(index)", rank: index + 1, name: "Player \(index)", songs: nil,
                         value: "120,000", detail: nil, selected: index == 21) {}
        })
        page.view.layoutSubtreeIfNeeded()
        page.table.selectedIndex = 21
        let clip = page.scroll.contentView
        let origin = clip.bounds.origin
        let destination = page.table.rectForRank(at: 21)
        try #require(!clip.documentVisibleRect.intersects(destination))
        page.viewDidDisappear()
        let wait = SelectedRowReveal.wait(staggerIndex: 21, animates: true)
        try await Task.sleep(for: wait + .seconds(SelectedRowReveal.scrollDuration))
        #expect(clip.bounds.origin == origin)
        page.viewDidAppear()
        #expect(page.table.selectedIndex == 21 && page.copyText == "Player 21")
        page.table.scrollSelectionToVisible()
        #expect(clip.documentVisibleRect.intersects(destination))
    }

    @Test(arguments: [1.0, 1.75])
    func nativePagerAndFooterGeometryRemainReachable(scale: Double) throws {
        let origin = try #require(URL(string: "http://127.0.0.1:48123"))
        let width: CGFloat = scale == 1 ? 900 : 360
        let page = AKRankingsPage(context: AKContext(model: MacAppModel(session: FestivalSession(factory: {
            try FestivalAPI(baseURL: origin, transport: URLSessionHTTPTransport())
        }), storage: nil), navigator: nil), identifier: "fst.full-rankings.rows", title: "Lead Rankings", textScale: scale)
        let window = akJourneyWindow(page, size: CGSize(width: width, height: 700))
        defer { window.close() }
        page.table.setRows([AKRankingRow(id: "me", rank: 2, name: "A longer fixture player", songs: "3 of 8 songs",
                                          value: "120,000", detail: nil, selected: true) {}])
        let row = try #require(page.table.rows.first)
        page.setFooter(row, identifier: "fst.full-rankings.spotlight-footer", label: "Open your statistics") {}
        page.setPager(RankingsPagerState(page: 2, totalPages: 3)) { _ in }
        page.pager.show(RankingsPagerState(page: 2, totalPages: 3), prefix: "fst.full-rankings")
        window.layoutIfNeeded()
        page.view.layoutSubtreeIfNeeded()
        let own = try #require(akRankingsEquivalenceFind(page.table, "fst.rankings.row.me"))
        let ownFrame = try #require(nativeHostedAccessibilityFrame(of: own, in: page.view))
        let footer = try #require(akRankingsEquivalenceFind(page.view, "fst.full-rankings.spotlight-footer"))
        let footerFrame = try #require(nativeHostedAccessibilityFrame(of: footer, in: page.view))
        #expect(footerFrame.height >= 48 && footerFrame.width >= width - 33)
        #expect(footerFrame.minY >= 0 && footerFrame.maxY <= 700)
        if scale > 1 {
            #expect(footerFrame.height > 50)
            #expect(footerFrame.height >= ownFrame.height - 1.5)
            #expect(footer.accessibilityLabel() == "Open your statistics")
            let standard = AKRankingsPage(context: AKContext(model: MacAppModel(session: FestivalSession(factory: {
                try FestivalAPI(baseURL: origin, transport: URLSessionHTTPTransport())
            }), storage: nil), navigator: nil), identifier: "fst.full-rankings.rows", title: "Lead Rankings", textScale: 1)
            let standardWindow = akJourneyWindow(standard, size: CGSize(width: width, height: 700))
            defer { standardWindow.close() }
            standard.table.setRows([AKRankingRow(id: "me", rank: 2, name: "A longer fixture player", songs: "3 of 8 songs",
                                                  value: "120,000", detail: nil, selected: true) {}])
            standard.setFooter(try #require(standard.table.rows.first), identifier: "fst.full-rankings.spotlight-footer",
                               label: "Open your statistics") {}
            standard.setPager(RankingsPagerState(page: 2, totalPages: 3)) { _ in }
            standard.pager.show(RankingsPagerState(page: 2, totalPages: 3), prefix: "fst.full-rankings")
            standardWindow.layoutIfNeeded()
            standard.view.layoutSubtreeIfNeeded()
            let standardFooter = try #require(akRankingsEquivalenceFind(standard.view, "fst.full-rankings.spotlight-footer"))
            let standardFrame = try #require(nativeHostedAccessibilityFrame(of: standardFooter, in: standard.view))
            #expect(footerFrame.height > standardFrame.height,
                    "enlarged \(footerFrame.height), standard \(standardFrame.height)")
        }
        let ids = ["page-first", "page-previous", "page-info", "page-next", "page-last"]
        var frames: [CGRect] = []
        for id in ids {
            let control = try #require(akRankingsEquivalenceFind(page.pager, "fst.full-rankings.\(id)"))
            let frame = try #require(nativeHostedAccessibilityFrame(of: control, in: page.view))
            let target = id == "page-info" ? try #require(control.superview as? AKCardView) : control
            let own = akRankingsEquivalenceFrame(target, in: page.view)
            #expect(abs(frame.minX - own.minX) <= 1, "\(id): AX \(frame), native \(own)")
            #expect(frame.minY >= footerFrame.maxY - 0.5 && frame.maxY <= 700 + 0.5)
            #expect(frame.maxY <= own.maxY + 1)
            #expect(frame.intersects(own) && frame.width > 0 && frame.height > 0)
            if id == "page-info" {
                #expect(frame.height >= 44 && own.height >= 44)
                #expect(frame.width >= 52 && own.width >= 52)
            } else {
                #expect(frame.width >= 44 && own.width >= 44)
                #expect(frame.height >= 44 && own.height >= 44)
                #expect(control.isAccessibilityEnabled())
            }
            frames.append(frame)
        }
        #expect(frames.indices.dropFirst().allSatisfy { frames[$0].minX >= frames[$0 - 1].maxX })
        let image = try akJourneyBitmap(window, name: "rankings-pager-\(scale)")
        #expect(nativeHostedContent(image).inkFraction > 0)
        page.pager.show(RankingsPagerState(page: 1, totalPages: 3), prefix: "fst.full-rankings")
        #expect(akRankingsEquivalenceFind(page.pager, "fst.full-rankings.page-first")?.isAccessibilityEnabled() == false)
        #expect(akRankingsEquivalenceFind(page.pager, "fst.full-rankings.page-previous")?.isAccessibilityEnabled() == false)
        #expect(akRankingsEquivalenceFind(page.pager, "fst.full-rankings.page-next")?.isAccessibilityEnabled() == true)
    }

    @Test func fullFooterBackingIsOpaqueOnlyWhenItsMaterialRequestsIt() throws {
        let origin = try #require(URL(string: "http://127.0.0.1:48123"))
        let session = FestivalSession(factory: { try FestivalAPI(baseURL: origin, transport: AKRankingsEquivalenceTransport()) })
        let board = AKRankingsPage(context: AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil),
                                   identifier: "fst.full-rankings.rows", title: "Lead Rankings")
        let row = AKRankingRow(id: "fixture", rank: 3, name: "Fixture Player", songs: nil, value: "123", detail: nil, selected: true) {}
        _ = board.view
        board.setFooter(row, identifier: "fst.full-rankings.spotlight-footer")
        let button = try #require(akRankingsEquivalenceFind(board.view, "fst.full-rankings.spotlight-footer") as? NSButton)
        let size = CGSize(width: 402, height: 200)
        let root = NSView(frame: CGRect(origin: .zero, size: size))
        root.wantsLayer = true
        board.view.frame = root.bounds
        board.view.autoresizingMask = [.width, .height]
        root.addSubview(board.view)
        let window = nativeHostedWindow(root, size: size)
        defer { window.close() }
        for surface in AKRankingsEquivalenceSurface.allCases {
            let distance = try akRankingsEquivalenceFooterDistance(board, root, button, surface)
            if surface.opaque { #expect(distance <= 3.0 / 255, "\(surface): \(distance)") }
            else { #expect(distance > 20.0 / 255, "\(surface): \(distance)") }
        }
    }

    @Test func bandBoardHasNamedRowsAndPager() async throws {
        let transport = AKRankingsEquivalenceTransport()
        let context = try await akRankingsEquivalenceContext(transport)
        let board = AKBandRankingsViewController(context: context, type: BandType.duets.rawValue, metric: "totalscore", page: 1)
        let window = akJourneyWindow(board, size: CGSize(width: 650, height: 700))
        defer { window.close() }
        try await akJourneyAwait {
            board.view.layoutSubtreeIfNeeded()
            return board.table.rows.count >= 2 && !board.pager.isHidden
                && akBoardRowReady(board.table, 0) && akBoardRowReady(board.table, 1)
        }
        #expect(board.title == "Duos Rankings")
        #expect(board.table.rows[0].name.contains("Band 1 Member A") && board.table.rows[0].name.contains("Band 1 Member B"))
        #expect(board.table.rows[1].name.contains("Band 2 Member A") && board.table.rows[1].name.contains("Band 2 Member B"))
        let nodes = akJourneyAX(board.view)
        #expect(nodes.contains { $0.id == "fst.band-rankings.row.fixture-team-1" && $0.role == "AXButton" })
        #expect(nodes.contains { $0.id == "fst.band-rankings.page-info" })
        let first = try #require(board.table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let second = try #require(board.table.view(atColumn: 0, row: 1, makeIfNecessary: true))
        let firstFrame = first.convert(first.bounds, to: board.view), secondFrame = second.convert(second.bounds, to: board.view)
        #expect(abs(firstFrame.width - secondFrame.width) < 1 && firstFrame.maxY >= secondFrame.minY)
        #expect(abs(firstFrame.minY - secondFrame.maxY) <= 4)
        #expect(!nodes.contains { $0.role == "AXSeparator" || $0.name.localizedCaseInsensitiveContains("separator") })
    }

    @Test(arguments: [false, true])
    func bandBoardScrollRetainsNamedRowsAndPagerAfterTheLastRow(song: Bool) async throws {
        let transport = AKRankingsEquivalenceTransport()
        let context = try await akRankingsEquivalenceContext(transport)
        let board: AKRankingsPage
        let prefix: String
        if song {
            let value = try #require(try await context.session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
            board = AKSongBandLeaderboardViewController(context: context, song: value, type: BandType.duets.rawValue, page: 1, focus: nil)
            prefix = "fst.song-band-leaderboard"
        } else {
            board = AKBandRankingsViewController(context: context, type: BandType.duets.rawValue, metric: "totalscore", page: 1)
            prefix = "fst.band-rankings"
        }
        let size = CGSize(width: 402, height: 650)
        let window = akJourneyWindow(board, size: size)
        defer { window.close() }
        try await akJourneyAwait {
            board.view.layoutSubtreeIfNeeded()
            return board.table.rows.count >= 25 && !board.pager.isHidden && akBoardRowReady(board.table, 0)
        }
        let last = board.table.rows.count - 1
        let maximum = max(0, (board.scroll.documentView?.frame.height ?? 0) - board.scroll.contentView.bounds.height)
        #expect(maximum >= 345)
        let layer = try #require(board.scroll.contentView.layer)
        var ramp: CAGradientLayer?
        for surface in AKRankingsEquivalenceSurface.allCases {
            board.scroll.surfaceSettings = { surface.settings }
            board.table.surfaceSettings = { surface.settings }
            let chrome = akRankingsEquivalenceFrame(board.scroll, in: board.view).maxY
            let near = CGRect(x: 0, y: chrome - 10, width: size.width, height: 9)
            let far = CGRect(x: 0, y: chrome - 160, width: size.width, height: 120)
            let fade = CGRect(x: 0, y: chrome - ScrollEdgeFade.distance, width: size.width, height: ScrollEdgeFade.distance)
            var bright = 0
            for (step, value) in [300, 309, 315, 318, 327, 330, 336, 345].enumerated() {
                let offset = CGFloat(value)
                board.scroll.contentView.scroll(to: NSPoint(x: 0, y: min(offset, maximum)))
                board.scroll.reflectScrolledClipView(board.scroll.contentView)
                board.view.layoutSubtreeIfNeeded()
                let clip = board.scroll.contentView.documentVisibleRect
                let crossing = (0..<board.table.rows.count).filter { index in
                    let frame = board.table.convert(board.table.rect(ofRow: index), to: board.scroll.documentView)
                    return frame.minY < clip.maxY && frame.maxY > clip.maxY - 40
                }
                #expect(!crossing.isEmpty, "\(surface) at \(offset)")
                for index in crossing {
                    try await akJourneyAwait { akBoardRowReady(board.table, index) }
                    let row = try #require(board.table.view(atColumn: 0, row: index, makeIfNecessary: true))
                    #expect(row.accessibilityRole() == .button && row.accessibilityLabel()?.isEmpty == false)
                    #expect(row.isAccessibilityEnabled())
                }
                let image = try akJourneyBitmap(window, name: "\(prefix)-mid-\(surface.rawValue)-\(step)")
                #expect(nativeHostedBrightSamples(in: far, of: image, hostSize: size, threshold: 100) > 0)
                bright += nativeHostedBrightSamples(in: near, of: image, hostSize: size, threshold: 100)
                if surface == .standard {
                    let mask = try #require(layer.mask as? CAGradientLayer)
                    if let ramp { #expect(ramp === mask) } else { ramp = mask }
                    let start = try #require(mask.locations?.first?.doubleValue)
                    #expect(abs((1 - start) * mask.bounds.height - ScrollEdgeFade.distance) < 0.5)
                    if step == 0 {
                        let pixels = try #require(CGContext(data: nil, width: 1, height: Int(mask.bounds.height),
                                                           bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                        // A bitmap context is bottom-up; match the actual clip before sampling its mask.
                        if board.scroll.contentView.isFlipped {
                            pixels.translateBy(x: 0, y: mask.bounds.height)
                            pixels.scaleBy(x: 1, y: -1)
                        }
                        mask.render(in: pixels)
                        let bytes = try #require(pixels.data?.assumingMemoryBound(to: UInt8.self))
                        #expect(bytes[3] > 245)
                        #expect(bytes[(pixels.height - 20) * 4 + 3] > 105 && bytes[(pixels.height - 20) * 4 + 3] < 150)
                        let nearStart = pixels.height - Int(chrome - near.minY)
                        #expect((nearStart..<pixels.height).allSatisfy { bytes[$0 * 4 + 3] < 100 })
                        #expect(bytes[(pixels.height - 1) * 4 + 3] < 10)
                    }
                } else { #expect(layer.mask == nil) }
                guard [300, 315, 330, 345].contains(Int(offset)) else { continue }
                let nodes = akJourneyAX(board.view, includeSubviews: false)
                let rows = nodes.filter { node in
                    node.isElement && board.table.rows.contains { $0.identifier == node.id }
                }
                let crossed = rows.filter { akRankingsEquivalenceAXFrame($0, in: board.view).intersects(fade) }
                #expect(!crossed.isEmpty, "\(surface) AX rows at \(offset): \(rows.map(\.id))")
                for node in crossed {
                    let model = try #require(board.table.rows.first { $0.identifier == node.id })
                    #expect(node.role == "AXButton" && node.enabled && node.name == model.accessibilityLabel)
                    #expect(akRankingsEquivalenceAXFrame(node, in: board.view).height >= 44)
                }
                let rowFrames = rows.map { akRankingsEquivalenceAXFrame($0, in: board.view) }
                let strays = nodes.filter { node in
                    let frame = akRankingsEquivalenceAXFrame(node, in: board.view)
                    guard node.isElement, frame.intersects(fade), frame.height < 325,
                          !board.table.rows.contains(where: { $0.identifier == node.id }),
                          !node.id.hasPrefix("\(prefix).page"),
                          node.id != "fst.band-rankings.band-type-menu" else { return false }
                    return !rowFrames.contains { $0.insetBy(dx: -1, dy: -1).contains(frame) }
                }
                #expect(strays.isEmpty, "\(surface) stray AX elements at \(offset): \(strays.map(\.id))")
                let order = rows.compactMap { node in board.table.rows.firstIndex { $0.identifier == node.id } }
                #expect(order == order.sorted(), "\(prefix), \(surface): \(order)")
                let pagerIndex = try #require(nodes.firstIndex { $0.id == "\(prefix).page-first" })
                let lastIndex = try #require(nodes.lastIndex { node in board.table.rows.contains { $0.identifier == node.id } })
                #expect(lastIndex < pagerIndex)
                for (suffix, name, enabled) in [("first", "First", false), ("previous", "Previous", false),
                                                  ("next", "Next", true), ("last", "Last", true)] {
                    let node = try #require(nodes.first { $0.id == "\(prefix).page-\(suffix)" })
                    let frame = akRankingsEquivalenceAXFrame(node, in: board.view)
                    #expect(node.role == "AXButton" && node.name.contains(name) && node.enabled == enabled)
                    #expect(frame.width >= 44 && frame.height >= 44 && frame.minY >= chrome - 1,
                            "\(suffix) \(frame) vs \(chrome)")
                }
                let info = try #require(nodes.first { $0.id == "\(prefix).page-info" })
                let infoFrame = akRankingsEquivalenceAXFrame(info, in: board.view)
                #expect(info.name.contains("Page") && infoFrame.width >= 44 && infoFrame.height >= 44 && infoFrame.minY >= chrome - 1,
                        "info \(infoFrame) vs \(chrome)")
            }
            if surface == .standard {
                #expect(bright == 0, "Row text must fade out immediately above the pager")
            } else {
                #expect(bright > 0, "A hard edge must keep the crossing text bright on \(surface)")
            }
            board.table.scrollRowToVisible(last)
            let end = max(0, (board.scroll.documentView?.frame.height ?? 0) - board.scroll.contentView.bounds.height)
            board.scroll.contentView.scroll(to: NSPoint(x: 0, y: end))
            board.scroll.reflectScrolledClipView(board.scroll.contentView)
            board.view.layoutSubtreeIfNeeded()
            try await akJourneyAwait { akBoardRowReady(board.table, last) && akBoardRowReady(board.table, last - 1) }
            #expect(layer.mask == nil)
            let row = try #require(board.table.view(atColumn: 0, row: last, makeIfNecessary: true))
            let previous = try #require(board.table.view(atColumn: 0, row: last - 1, makeIfNecessary: true))
            #expect(row.accessibilityRole() == .button && row.accessibilityLabel()?.isEmpty == false)
            #expect(row.isAccessibilityEnabled())
            let lastFrame = try #require(nativeHostedAccessibilityFrame(of: row, in: board.view))
            let previousFrame = try #require(nativeHostedAccessibilityFrame(of: previous, in: board.view))
            let pager = try #require(akRankingsEquivalenceFind(board.pager, "\(prefix).page-first"))
            let pagerFrame = try #require(nativeHostedAccessibilityFrame(of: pager, in: board.view))
            #expect(lastFrame.maxY <= chrome + 0.5 && lastFrame.maxY >= chrome - 12)
            #expect(abs(pagerFrame.minY - lastFrame.maxY - 8) <= 1.5)
            let image = try akJourneyBitmap(window, name: "\(prefix)-end-\(surface.rawValue)")
            let lastBright = nativeHostedBrightSamples(in: lastFrame, of: image, hostSize: size, threshold: 100)
            let previousBright = nativeHostedBrightSamples(in: previousFrame, of: image, hostSize: size, threshold: 100)
            #expect(previousBright > 0 && Double(lastBright) >= Double(previousBright) * 0.85)
            let info = try #require(akRankingsEquivalenceFind(board.pager, "\(prefix).page-info"))
            #expect(!info.isHiddenOrHasHiddenAncestor && info.accessibilityValue() as? String == (song ? "1 of 2" : "1 of 3"))
            #expect(akJourneyAX(board.view).contains { $0.id == "\(prefix).page-first" && $0.role == "AXButton" })
        }
    }

    @Test func playerBandsNativeRowsNameTheirRostersAndKeepKeyboardNavigation() async throws {
        let transport = AKRankingsEquivalenceTransport()
        let navigator = AKStateNavigator()
        let context = try await akRankingsEquivalenceContext(transport, navigator: navigator)
        let bands = AKPlayerBandsController(context: context, accountId: "fixture-player-1", displayName: "Fixture Player 1", group: .all)
        let window = akJourneyWindow(bands, size: CGSize(width: 900, height: 700))
        defer { window.close() }
        try await akJourneyAwait { bands.selectionCount > 0 }
        let payload = try await context.session.playerBands(accountId: "fixture-player-1", group: .all, page: 1, pageSize: 25)
        let scroll = try #require(bands.view.subviews.compactMap { $0 as? NSScrollView }.first { $0.documentView is NSTableView })
        let table = try #require(scroll.documentView as? NSTableView)
        for (index, entry) in payload.list.entries.enumerated() {
            table.scrollRowToVisible(index)
            bands.view.layoutSubtreeIfNeeded()
            let row = try #require(table.view(atColumn: 0, row: index, makeIfNecessary: true))
            #expect(row.accessibilityIdentifier() == "fst.player-bands.row.\(entry.id)")
            #expect(row.accessibilityRole() == .button && row.isAccessibilityEnabled())
            #expect(row.accessibilityHelp() == "Opens band")
            #expect(row.accessibilityLabel() == entry.membersLabel)
            #expect(row.accessibilityValue() as? String == "\(entry.appearanceCount.formatted()) songs together")
            let frame = try #require(nativeHostedAccessibilityFrame(of: row, in: bands.view))
            #expect(frame.width >= 800 && frame.height >= 48)
        }
        table.scrollRowToVisible(0)
        bands.selectedIndex = 0
        bands.activateSelection()
        let first = try #require(payload.list.entries.first)
        #expect(navigator.pushed == [.band(bandId: first.bandId, name: first.membersLabel, bandType: first.bandType, teamKey: first.teamKey)])
    }

    @Test(arguments: [false, true])
    func nativeBoardLayoutKeepsOneColumnInTallOrSplitPane(split: Bool) async throws {
        let transport = AKRankingsEquivalenceTransport()
        let context = try await akRankingsEquivalenceContext(transport)
        let board = AKFullRankingsViewController(context: context.with(surface: split ? .trailingPane : .page),
                                                 instrument: .lead, metric: "totalscore", page: 1, focus: false)
        let size = split ? CGSize(width: 560, height: 760) : CGSize(width: 760, height: 1000)
        let window = akJourneyWindow(board, size: size)
        defer { window.close() }
        try await akJourneyAwait {
            board.view.layoutSubtreeIfNeeded()
            return board.table.rows.count == 3 && (0..<3).allSatisfy { akBoardRowReady(board.table, $0) }
        }
        let cells = try (0..<3).map { try #require(board.table.view(atColumn: 0, row: $0, makeIfNecessary: true)) }
        let frames = cells.map { $0.convert($0.bounds, to: board.view) }
        #expect(frames.allSatisfy { abs($0.minX - frames[0].minX) < 1 && abs($0.width - frames[0].width) < 1 })
        #expect(frames[1].maxY <= frames[0].minY && frames[2].maxY <= frames[1].minY)
        #expect(cells.allSatisfy { $0.accessibilityRole() == .button && $0.accessibilityLabel()?.isEmpty == false })
        #expect(akJourneyAX(board.view).filter { $0.id.hasPrefix("fst.rankings.row.") }.count == 3)
        #expect(!akJourneyAX(board.view).contains { $0.role == "AXSeparator" || $0.name.localizedCaseInsensitiveContains("separator") })
    }

    @Test func nativeFullAndBandMenusHonorTheCurrentExperimentalGate() async throws {
        let transport = AKRankingsEquivalenceTransport()
        let context = try await akRankingsEquivalenceContext(transport)
        let full = AKFullRankingsViewController(context: context, instrument: .lead, metric: "weighted", page: 1, focus: false)
        let fullWindow = akJourneyWindow(full)
        defer { fullWindow.close() }
        let band = AKBandRankingsViewController(context: context, type: BandType.duets.rawValue, metric: "fcrate", page: 1)
        let bandWindow = akJourneyWindow(band)
        defer { bandWindow.close() }
        try await akJourneyAwait { full.table.rows.count == 3 && band.table.rows.count == 25
            && !full.pager.isHidden && !band.pager.isHidden }
        let gate = UserDefaults.standard.bool(forKey: ExperimentalRanks.storageKey)
        #expect(full.pageMenus.rankBy?.selected == (gate ? "weighted" : "totalscore"))
        #expect(band.pageMenus.rankBy?.selected == (gate ? "fcrate" : "totalscore"))
        #expect(full.pageMenus.rankBy?.options.map(\.id) == (gate ? ["totalscore", "adjusted", "weighted", "fcrate", "maxscore"] : ["totalscore"]))
        #expect(band.pageMenus.rankBy?.options.map(\.id) == (gate ? ["totalscore", "adjusted", "weighted", "fcrate"] : ["totalscore"]))
        #expect(await transport.metrics("/api/rankings/Solo_Guitar").allSatisfy { $0 == (gate ? "weighted" : "totalscore") })
        #expect(await transport.metrics("/api/rankings/bands/Band_Duets").allSatisfy { $0 == (gate ? "fcrate" : "totalscore") })
    }

    @Test func experimentalSettingsNativeNameAndRivalsTabGate() async throws {
        let transport = AKRankingsEquivalenceTransport()
        let context = try await akRankingsEquivalenceContext(transport, account: "fixture-player-1")
        let settings = AKSettingsViewController(context: context, pane: .general, preferences: context.model.preferences)
        let window = akJourneyWindow(settings, size: CGSize(width: 900, height: 720))
        defer { window.close() }
        let id = "fst.settings.experimental-ranks"
        let toggle = try #require(akRankingsEquivalenceFind(settings.view, id) as? AKSettingsToggle)
        #expect(toggle.accessibilityRole() == .checkBox && toggle.accessibilityLabel() == "Enable Experimental Leaderboard Ranks")
        #expect(toggle.isAccessibilityEnabled() && !toggle.isHiddenOrHasHiddenAncestor)
        let enabled = context.model.preferences.bool(forKey: ExperimentalRanks.storageKey)
        #expect((toggle.accessibilityValue() as? NSNumber)?.boolValue == enabled)
        #expect(akJourneyAX(settings.view).filter { $0.id == id }.count == 1)
        let nodes = akJourneyAX(settings.view)
        let shop = try #require(nodes.firstIndex { $0.id == "fst.settings.shop-highlights" })
        let ranks = try #require(nodes.firstIndex { $0.id == id })
        #expect(shop < ranks)

        let rivals = AKRivalsController(context: context)
        let rivalsWindow = akJourneyWindow(rivals, size: CGSize(width: 900, height: 700))
        defer { rivalsWindow.close() }
        let tab = try #require(akRankingsEquivalenceFind(rivals.view, "fst.rivals.tab") as? NSSegmentedControl)
        tab.selectedSegment = 1
        _ = tab.sendAction(tab.action, to: tab.target)
        let path = "/api/player/fixture-player-1/leaderboard-rivals/Solo_Guitar"
        try await akRankingsEquivalenceWait(transport, path, 1)
        let rank = try #require(akRankingsEquivalenceFind(rivals.view, "fst.rivals.rankBy") as? NSPopUpButton)
        #expect(rank.isHidden == !enabled)
        if !enabled {
            #expect(await transport.metrics(path).allSatisfy { $0 == "totalscore" })
            #expect(rivals.pageMenus.rankBy == nil)
        }
    }

    @Test func overviewMetricReloadUsesInjectedSettingsWithoutMutatingStandard() async throws {
        let transport = AKRankingsEquivalenceTransport()
        let context = try await akRankingsEquivalenceContext(transport)
        let suite = "fst.tests.ak-rankings-metric.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("fcrate", forKey: PagePreferences.leaderboardsRankByKey)
        let overview = AKLeaderboardsViewController(context: context, defaults: defaults)
        let window = akJourneyWindow(overview)
        defer { window.close() }
        let path = "/api/rankings/Solo_Guitar"
        let rankBy = "fst.rankings.rank-by-menu"
        try await akRankingsEquivalenceWait(transport, path, 1)
        #expect(await transport.metrics(path).allSatisfy { $0 == "totalscore" })
        #expect(!overview.toolbarActions.contains { $0.identifier.rawValue == rankBy })
        defaults.set(true, forKey: ExperimentalRanks.storageKey)
        try await akRankingsEquivalenceWait(transport, path, 2)
        #expect(await transport.metrics(path).last == "fcrate")
        #expect(overview.pageMenus.rankBy?.selected == "fcrate")
        #expect(overview.pageMenus.rankBy?.options.map(\.id) == ["totalscore", "adjusted", "weighted", "fcrate", "maxscore"])
        #expect(overview.toolbarActions.filter { $0.identifier.rawValue == rankBy }.map(\.title) == ["Rank By"])
        #expect(overview.toolbarActions.first { $0.identifier.rawValue == rankBy }?.isEnabled == true)
        defaults.set(false, forKey: ExperimentalRanks.storageKey)
        try await akRankingsEquivalenceWait(transport, path, 3)
        #expect(await transport.metrics(path).last == "totalscore")
        #expect(defaults.string(forKey: PagePreferences.leaderboardsRankByKey) == "fcrate")
        #expect(!overview.toolbarActions.contains { $0.identifier.rawValue == rankBy })
    }

    @Test(arguments: [402, 1000])
    func bandRankingsNextPagesInPlaceWithOneSetOfNativeControls(width: Int) async throws {
        let transport = AKRankingsEquivalenceTransport()
        let context = try await akRankingsEquivalenceContext(transport)
        let board = AKBandRankingsViewController(context: context, type: BandType.duets.rawValue, metric: "totalscore", page: 1)
        let window = akJourneyWindow(board, size: CGSize(width: CGFloat(width), height: 700))
        defer { window.close() }
        let prefix = "fst.band-rankings"
        try await akJourneyAwait {
            board.table.rows.count == 25 && board.table.rows.first?.rank == 1 && !board.pager.isHidden
                && akBoardRowReady(board.table, 0)
        }
        let info = try #require(akRankingsEquivalenceFind(board.pager, "\(prefix).page-info"))
        let next = try #require(akRankingsEquivalenceFind(board.pager, "\(prefix).page-next") as? NSButton)
        let suffixes = ["first", "previous", "info", "next", "last"]
        let ids = suffixes.map { "\(prefix).page-\($0)" }
        #expect(info.accessibilityValue() as? String == "1 of 3")
        #expect(akJourneyAX(board.view).filter { ids.contains($0.id) && $0.isElement }.map(\.id) == ids)
        try akJourneyPress(next)
        try await akJourneyAwait {
            board.table.rows.count == 25 && board.table.rows.first?.rank == 26 && akBoardRowReady(board.table, 0)
                && info.accessibilityValue() as? String == "2 of 3"
        }
        #expect(board.table.rows.last?.rank == 50)
        #expect(board.title == "Duos Rankings")
        #expect(akRankingsEquivalenceFind(board.pager, "\(prefix).page-info") === info)
        #expect(akRankingsEquivalenceFind(board.pager, "\(prefix).page-next") === next)
        let nodes = akJourneyAX(board.view).filter { ids.contains($0.id) && $0.isElement }
        #expect(nodes.map(\.id) == ids)
        #expect(nodes.filter { $0.id != "\(prefix).page-info" }.allSatisfy { $0.enabled })
        #expect(nodes.map(\.name) == ["First Page", "Previous Page", "Page", "Next Page", "Last Page"])
        #expect(nodes.map(\.role) == ["AXButton", "AXButton", "AXIncrementor", "AXButton", "AXButton"])
        let chrome = akRankingsEquivalenceFrame(board.scroll, in: board.view).maxY
        var previous: CGRect?
        for node in nodes {
            let frame = akRankingsEquivalenceAXFrame(node, in: board.view)
            let control = try #require(akRankingsEquivalenceFind(board.pager, node.id))
            let card = try #require(control.superview as? AKCardView)
            let drawn = akRankingsEquivalenceFrame(card, in: board.view)
            #expect(frame.width >= 44 && frame.height >= 44 && frame.minY >= chrome)
            #expect(abs(frame.minX - drawn.minX) <= 1 && abs(frame.maxX - drawn.maxX) <= 1
                    && abs(frame.minY - drawn.minY) <= 1 && abs(frame.maxY - drawn.maxY) <= 1,
                    "\(width) \(node.id): AX \(frame), card \(drawn)")
            if let previous { #expect(frame.minX >= previous.maxX + 8) }
            previous = frame
        }
    }

    @Test(arguments: ["fst.band.member.fixture-band-1-a", "fst.band.song-row.fixture-pulse"])
    func bandDetailMemberAndSongPressOpenTheirNativeRoutes(identifier: String) async throws {
        let transport = AKRankingsEquivalenceTransport()
        let navigator = AKStateNavigator()
        let context = try await akRankingsEquivalenceContext(transport, navigator: navigator)
        let band = AKBandDetailController(context: context, bandId: "fixture-band-1", name: "Fixture Band",
                                          bandType: BandType.duets.rawValue, teamKey: "fixture-team-1")
        let window = akJourneyWindow(band, size: CGSize(width: 1100, height: 1200))
        defer { window.close() }
        try await akJourneyAwait { akRankingsEquivalenceFind(band.view, identifier) is NSButton }
        #expect(akRankingsEquivalenceFind(band.view, "fst.band.stat.statistics.total-score-rank") != nil)
        let gate = UserDefaults.standard.bool(forKey: ExperimentalRanks.storageKey)
        for tile in ["adjusted-rank", "weighted-rank", "fc-rate-rank"] {
            #expect((akRankingsEquivalenceFind(band.view, "fst.band.stat.statistics.\(tile)") != nil) == gate)
        }
        let control = try #require(akRankingsEquivalenceFind(band.view, identifier) as? NSButton)
        #expect(control.accessibilityRole() == .button && control.accessibilityLabel()?.isEmpty == false)
        try akRankingsEquivalencePress(band.view, identifier)
        if identifier.contains(".member.") {
            #expect(navigator.pushed == [.player(accountId: "fixture-band-1-a", displayName: "Band 1 Member A")])
        } else if case let .songDetail(song)? = navigator.pushed.first {
            #expect(song.songId == "fixture-pulse")
        } else { Issue.record("Band song opened \(navigator.pushed)") }
    }

    @Test func songBandPreviewPressOpensTheExactNativeBand() async throws {
        let transport = AKRankingsEquivalenceTransport()
        let navigator = AKStateNavigator()
        let context = try await akRankingsEquivalenceContext(transport, navigator: navigator)
        let song = try #require(try await context.session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let detail = AKSongDetailPage(song: song, context: context)
        let window = akJourneyWindow(detail, size: CGSize(width: 1000, height: 1000))
        defer { window.close() }
        let id = "fst.song-detail.band-row.Band_Duets.0"
        try await akJourneyAwait { akRankingsEquivalenceFind(detail.view, id) != nil }
        let control = try #require(akRankingsEquivalenceFind(detail.view, id) as? NSButton)
        let payload = try await context.session.songBandLeaderboards(songId: song.songId, accountId: nil)
        let entry = try #require(payload.response.preview(for: .duets).entries.first)
        let accuracy = 96.5.formatted(.number.precision(.fractionLength(1)))
        let spoken = "Rank 1, Band 1 Member A + Band 1 Member B, score \(94_500.formatted()), 5 stars, full combo, accuracy \(accuracy)%"
        #expect(entry.rank == 1 && entry.membersLabel == "Band 1 Member A + Band 1 Member B")
        #expect(entry.score == 94_500 && entry.stars == 5 && entry.isFullCombo && entry.accuracy == 965_000)
        #expect(SongBandPreviewText.spokenLabel(entry, selected: false) == spoken)
        #expect(control.accessibilityRole() == .button && control.accessibilityLabel() == spoken)
        #expect(control.accessibilityHelp() == "Opens band. \(spoken)")
        #expect(akJourneyAX(detail.view).filter { $0.id == id && $0.isElement }.map(\.name) == [spoken])
        try akRankingsEquivalencePress(detail.view, id)
        guard case let .band(bandId, name, type, team)? = navigator.pushed.first else {
            Issue.record("Song band preview opened \(navigator.pushed)")
            return
        }
        #expect(bandId == "fixture-band-1" && name == entry.membersLabel && type == BandType.duets.rawValue && team == "fixture-team-1")
    }
}
#endif
