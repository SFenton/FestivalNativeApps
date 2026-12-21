#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import QuartzCore
import Testing
@testable import FestivalUI

// MARK: - Loopback profile evidence

private actor AKEquivalenceTransport: HTTPTransport {
    private let upstream = URLSessionHTTPTransport()
    private var paths: [String] = []
    private var bandMode = 0
    private var bands: [CheckedContinuation<Void, Never>] = []
    private var bandRequests = 0
    private var bandWaiters: [Int: [CheckedContinuation<Void, Never>]] = [:]
    private var held: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var failures: Set<String> = []
    private var replacements: [String: Int] = [:]
    private var completed: [String: Int] = [:]
    let emptyBuckets: Bool
    let threeBuckets: Bool
    let board: Bool

    init(emptyBuckets: Bool = false, threeBuckets: Bool = false, board: Bool = false) {
        self.emptyBuckets = emptyBuckets
        self.threeBuckets = threeBuckets
        self.board = board
    }

    func holdBands() { bandMode = 1 }
    func releaseBands(fail: Bool = false) {
        bandMode = fail ? 2 : 0
        let waiting = bands
        bands = []
        waiting.forEach { $0.resume() }
    }
    func requests() -> [String] { paths }

    func hold(_ path: String) { if held[path] == nil { held[path] = [] } }
    func release(_ path: String) {
        let pending = held.removeValue(forKey: path) ?? []
        pending.forEach { $0.resume() }
    }
    func fail(_ path: String) { failures.insert(path) }
    func recover(_ path: String) { failures.remove(path) }
    func replace(_ path: String, rank: Int) { replacements[path] = rank }
    func count(_ path: String, finished: Bool = false) -> Int {
        finished ? completed[path, default: 0] : paths.filter { $0 == path }.count
    }

    func waitForBands(_ minimum: Int) async {
        if bandRequests >= minimum { return }
        await withCheckedContinuation { bandWaiters[minimum, default: []].append($0) }
    }

    func cancelBandWaiters() {
        let pending = bandWaiters.values.flatMap { $0 }
        bandWaiters = [:]
        pending.forEach { $0.resume() }
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true else {
            throw FestivalAPIError.forbiddenRequestHeader
        }
        let path = url.path
        paths.append(path)
        defer { completed[path, default: 0] += 1 }
        if held[path] != nil { await withCheckedContinuation { held[path, default: []].append($0) } }
        if failures.contains(path) {
            return HTTPResult(status: 503, data: Data(#"{"status":"fixture_failure"}"#.utf8))
        }
        if path == "/api/player/fixture-player-1/bands" {
            bandRequests += 1
            let ready = bandWaiters.keys.filter { $0 <= bandRequests }
            for minimum in ready {
                bandWaiters.removeValue(forKey: minimum)?.forEach { $0.resume() }
            }
            if bandMode == 1 { await withCheckedContinuation { bands.append($0) } }
            if bandMode == 2 { return HTTPResult(status: 503, data: Data(#"{"status":"fixture_failure"}"#.utf8)) }
        }
        if board, path == "/api/leaderboard/fixture-pulse/Solo_Guitar" {
            let publication = try #require(request.value(forHTTPHeaderField: "X-FST-Publication-Id"))
            let rows = (1...6).map { rank in
                let account = rank == 3 ? "fixture-player-1" : "fixture-other-\(rank)"
                return #"{"accountId":"\#(account)","displayName":"Row \#(rank)","score":\#(99_000 - rank),"rank":\#(rank)}"#
            }.joined(separator: ",")
            return HTTPResult(status: 200, data: Data("""
            {"songId":"fixture-pulse","instrument":"Solo_Guitar","count":6,"localEntries":6,"totalEntries":6,"entries":[\(rows)]}
            """.utf8), headers: ["X-FST-Publication-Id": publication])
        }
        let result = try await upstream.send(request)
        if let rank = replacements[path], result.status == 200 {
            var object = try #require(try JSONSerialization.jsonObject(with: result.data) as? [String: Any])
            if path.hasSuffix("/history") {
                var history = try #require(object["history"] as? [[String: Any]])
                let latest = try #require(history.indices.max {
                    (history[$0]["snapshotDate"] as? String ?? "") < (history[$1]["snapshotDate"] as? String ?? "")
                })
                history[latest]["totalScoreRank"] = rank
                object["history"] = history
            } else {
                object["totalScoreRank"] = rank
            }
            return HTTPResult(status: result.status, data: try JSONSerialization.data(withJSONObject: object),
                              headers: ["X-FST-Publication-Id": try #require(result.header("X-FST-Publication-Id"))])
        }
        if emptyBuckets, path == "/api/player/fixture-rank-unranked", result.status == 200 {
            var object = try #require(try JSONSerialization.jsonObject(with: result.data) as? [String: Any])
            let scores = try #require(object["scores"] as? [[String: Any]])
            object["scores"] = scores.map { score in
                var copy = score
                copy.removeValue(forKey: "rk")
                copy.removeValue(forKey: "te")
                return copy
            }
            return HTTPResult(status: result.status, data: try JSONSerialization.data(withJSONObject: object),
                              headers: ["X-FST-Publication-Id": try #require(result.header("X-FST-Publication-Id"))])
        }
        if threeBuckets, path == "/api/player/fixture-player-2", result.status == 200 {
            var object = try #require(try JSONSerialization.jsonObject(with: result.data) as? [String: Any])
            var scores = try #require(object["scores"] as? [[String: Any]])
            try #require(scores.count >= 2)
            for (index, rank) in [(0, 1), (1, 10)] {
                scores[index]["rk"] = rank
                scores[index]["te"] = 100
            }
            var third = scores[0]
            third["si"] = "fixture-percentile"
            third["rk"] = 50
            third["te"] = 100
            scores.append(third)
            object["scores"] = scores
            object["totalScores"] = scores.count
            return HTTPResult(status: result.status, data: try JSONSerialization.data(withJSONObject: object),
                              headers: ["X-FST-Publication-Id": try #require(result.header("X-FST-Publication-Id"))])
        }
        return result
    }
}

@MainActor
private func akEquivalenceSession(_ transport: AKEquivalenceTransport? = nil, selected: Bool = false) async throws -> FestivalSession {
    let origin = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: origin, transport: transport ?? AKEquivalenceTransport())
    let identity = selected ? try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: "fixture-player-1", displayName: "Fixture Player 1")) : nil
    let defaults = try #require(UserDefaults(suiteName: "fst.tests.ak-equivalence.\(UUID().uuidString)"))
    return FestivalSession(factory: { client }, selectionStorage: defaults, debugSelectedPlayer: identity)
}

@MainActor
private func akEquivalenceContext(_ session: FestivalSession, navigator: AKStateNavigator? = nil) -> AKContext {
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: .statistics)
    navigator?.context = context
    return context
}

@MainActor
private func akEquivalenceView(_ root: NSView, _ id: String) -> NSView? {
    root.layoutSubtreeIfNeeded()
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akEquivalenceView($0, id) }.first
}

@MainActor
private func akEquivalenceIndex(_ nodes: [AKJourneyAXNode], _ id: String) throws -> Int {
    try #require(nodes.firstIndex { $0.id == id }, "Missing \(id): \(nodes.map(\.id))")
}

@MainActor
private func akEquivalenceRows(_ root: NSView) -> [NSView] {
    let own = root.accessibilityIdentifier().hasPrefix("fst.player.bands.row.") ? [root] : []
    return own + root.subviews.flatMap(akEquivalenceRows)
}

@MainActor
private func akEquivalenceSpinners(_ root: NSView) -> [NSProgressIndicator] {
    let own = (root as? NSProgressIndicator).map { [$0] } ?? []
    return own + root.subviews.flatMap(akEquivalenceSpinners)
}

@MainActor
private func akEquivalenceText(_ root: NSView) -> [String] {
    let own = (root as? NSTextField).map { [$0.stringValue] } ?? []
    return own + root.subviews.flatMap(akEquivalenceText)
}

@MainActor
private func akEquivalenceRetry(_ page: AKPlayerProfileController, _ id: String) throws -> NSButton {
    let state = try #require(akEquivalenceView(page.view, id))
    let button = try #require(qzNativeControl("fst.status.retry", in: state) as? NSButton)
    #expect(button.isEnabled && !button.isHiddenOrHasHiddenAncestor)
    #expect(button.accessibilityLabel() == "Retry" && button.accessibilityRole() == .button)
    #expect(button.frame.height >= 28)
    let nodes = akJourneyAX(state)
    let title = try #require(nodes.firstIndex { $0.id == "fst.status.title" && $0.role == "AXHeading" })
    let retry = try akEquivalenceIndex(nodes, "fst.status.retry")
    #expect(title < retry)
    return button
}

@MainActor
private func akEquivalenceWait(_ transport: AKEquivalenceTransport, _ path: String, _ minimum: Int,
                               finished: Bool = false) async throws {
    var budget = NativeHostedPollBudget(.seconds(12))
    while await transport.count(path, finished: finished) < minimum, !budget.isExhausted {
        try await budget.sleep(for: .milliseconds(40))
    }
    let count = await transport.count(path, finished: finished)
    try #require(count >= minimum, "\(path): \(count) requests")
}

private func akEquivalenceRank(_ account: String) -> String { "/api/rankings/Solo_Guitar/\(account)" }
private func akEquivalenceHistory(_ account: String) -> String { "\(akEquivalenceRank(account))/history" }

@MainActor
@Suite(.serialized)
struct AKProfileEquivalenceTests {
    @Test func profileHeadingAndScoredRankKeepTheirNativeValues() async throws {
        let session = try await akEquivalenceSession(selected: true)
        let page = AKPlayerProfileController(context: akEquivalenceContext(session), accountId: "fixture-player-1", displayName: nil)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akEquivalenceView(page.view, "fst.player.global-rank.Solo_Guitar.available") != nil }
        let nodes = akJourneyAX(page.view)
        let available = try akEquivalenceIndex(nodes, "fst.player.available")
        let heading = try #require(nodes.dropFirst(available + 1).first { !$0.name.isEmpty })
        #expect(heading.id == "fst.player.overview.heading" && heading.name == "Global Statistics" && heading.role == "AXHeading")
        #expect(!nodes.contains { ["fst.player.name", "fst.player.unverified", "fst.player.preview-changed", "fst.player.action-error"].contains($0.id) })
        let rank = try #require(nodes.first { $0.id == "fst.player.stat.Solo_Guitar.global-rank" })
        #expect(rank.name == "Global Rank" && rank.value == "#1" && rank.role == "AXStaticText")
        #expect(nodes.contains { $0.id == "fst.player.stat.Solo_Guitar.total-score" && $0.value != "—" && !$0.value.isEmpty })
    }

    @Test func instrumentHeadingKeepsItsDecorativeIconOutOfTheNativeAXOrder() async throws {
        let session = try await akEquivalenceSession()
        let context = akEquivalenceContext(session)
        context.visibleInstruments = [.lead]
        let page = AKPlayerProfileController(context: context, accountId: "fixture-player-1", displayName: nil, textScale: 1.75)
        let window = akJourneyWindow(page, size: CGSize(width: 420, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akEquivalenceView(page.view, "fst.player.instrument.Solo_Guitar") != nil }
        let icon = try #require(qzNativeControl("fst.player.instrument.Solo_Guitar.icon", in: page.view) as? NSImageView)
        let heading = try #require(qzNativeControl("fst.player.instrument.Solo_Guitar.heading", in: page.view) as? NSTextField)
        let nodes = akJourneyAX(page.view)
        #expect(icon.image != nil && icon.frame.width == 48 && icon.frame.height == 48)
        #expect(!icon.isAccessibilityElement() && icon.cell?.isAccessibilityElement() != true)
        #expect(!nodes.contains { $0.id == "fst.player.instrument.Solo_Guitar.icon" })
        #expect(nodes.filter { $0.id == "fst.player.instrument.Solo_Guitar.heading" }.count == 1)
        #expect(nodes.contains { $0.id == "fst.player.instrument.Solo_Guitar.heading" && $0.name == "Lead" && $0.role == "AXHeading" })
        #expect(icon.superview === heading.superview)
        #expect(icon.frame.maxX <= heading.frame.minX && abs(icon.frame.midY - heading.frame.midY) < 1)
        #expect(heading.font?.pointSize ?? 0 > NSFont.preferredFont(forTextStyle: .title2).pointSize)
    }

    @Test func chartKeepsItsOlderPageAcrossUnrelatedRendersAndResetsOnlyForDifferentData() async throws {
        let transport = AKEquivalenceTransport()
        await transport.holdBands()
        defer { Task { await transport.releaseBands() } }
        let session = try await akEquivalenceSession(transport)
        let context = akEquivalenceContext(session)
        context.visibleInstruments = [.lead]
        let suite = "fst.tests.ak-profile-chart.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let page = AKPlayerProfileController(context: context, accountId: "fixture-player-1", displayName: nil, settings: defaults)
        let window = akJourneyWindow(page, size: CGSize(width: 420, height: 750))
        defer { window.close() }
        let id = "fst.player.rank-history.Solo_Guitar"
        try await akJourneyAwait { akEquivalenceView(page.view, id) != nil }
        let chart = try #require(akEquivalenceView(page.view, id) as? AKProfileHistory)
        let older = try #require(qzNativeControl("\(id).older", in: chart) as? NSButton)
        let newer = try #require(qzNativeControl("\(id).newer", in: chart) as? NSButton)
        #expect(older.isEnabled && !newer.isEnabled)
        #expect(older.accessibilityPerformPress())
        #expect(newer.isEnabled && !akJourneyAX(chart).contains { $0.id == "\(id).2026-09-27" })
        #expect(akJourneyAX(chart).contains { $0.id == "\(id).2026-09-22" })
        await transport.releaseBands(fail: true)
        try await akJourneyAwait { akEquivalenceView(page.view, "fst.player.bands.error") != nil }
        #expect(akEquivalenceView(page.view, id) === chart)
        #expect(newer.isEnabled && !akJourneyAX(chart).contains { $0.id == "\(id).2026-09-27" })
        await transport.holdBands()
        try akJourneyPress(akEquivalenceRetry(page, "fst.player.bands.error"))
        #expect(akEquivalenceView(page.view, id) === chart)
        #expect(newer.isEnabled)
        await transport.releaseBands()
        try await akJourneyAwait { akEquivalenceView(page.view, "fst.player.bands.group.quads") != nil }
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        #expect(akEquivalenceView(page.view, id) === chart)
        #expect(newer.isEnabled && !akJourneyAX(chart).contains { $0.id == "\(id).2026-09-27" })

        await page.refresh()
        try await akJourneyAwait { akEquivalenceView(page.view, id) != nil }
        #expect(akEquivalenceView(page.view, id) === chart)
        #expect(newer.isEnabled && !akJourneyAX(chart).contains { $0.id == "\(id).2026-09-27" })
        await transport.replace(akEquivalenceHistory("fixture-player-1"), rank: 7)
        await page.refresh()
        try await akJourneyAwait {
            akJourneyAX(page.view).contains { $0.id == "\(id).latest" && $0.name.contains("global rank 7") }
        }
        let replacement = try #require(akEquivalenceView(page.view, id) as? AKProfileHistory)
        #expect(replacement !== chart)
        #expect(akJourneyAX(replacement).contains { $0.id == "\(id).2026-09-27" })
        #expect((qzNativeControl("\(id).newer", in: replacement) as? NSButton)?.isEnabled == false)
    }

    @Test func statisticsGuardRetainsTheNativeWindowTitle() async throws {
        let session = try await akEquivalenceSession()
        let page = try #require(AKProfileRoutes.root(for: .statistics, context: akEquivalenceContext(session)))
        let window = akJourneyWindow(page)
        defer { window.close() }
        try await akJourneyAwait { akEquivalenceView(page.view, "fst.statistics.choose-profile") != nil }
        #expect(page.title == "Statistics")
        #expect(MacDestination.statistics.title == "Statistics")
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.statistics.choose-profile" && $0.name == "Choose Profile" })
    }

    @Test func profileRouteParticipatesInTheNativeBackdrop() async throws {
        let session = try await akEquivalenceSession()
        let model = MacAppModel(session: session, storage: nil, initial: .songs)
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        defer { withExtendedLifetime(owner) { window.close() } }
        owner.push(.player(accountId: "fixture-player-1", displayName: "Fixture Player 1"))
        let root = try #require(window.contentView)
        try await akJourneyAwait { akEquivalenceView(root, "fst.player.instrument.Solo_Guitar") != nil }
        func find(_ root: NSView) -> AKBackgroundHost? {
            if let backdrop = root as? AKBackgroundHost { return backdrop }
            return root.subviews.lazy.compactMap(find).first
        }
        let backdrop = try #require(find(root))
        let page = try #require(akEquivalenceView(root, "fst.player.instrument.Solo_Guitar"))
        let host = try #require(page.superview?.superview)
        #expect(backdrop.superview != nil && backdrop.layer?.backgroundColor != nil)
        #expect(backdrop.isDescendant(of: root) && host.isDescendant(of: root))
        #expect(backdrop.bounds.width > 0 && backdrop.bounds.height > 0)
        #expect(backdrop.superview?.subviews.first === backdrop)
    }

    @Test func realProfileRankHistoryUsesThePureEndpointAndHidesForUnranked() async throws {
        let transport = AKEquivalenceTransport()
        let session = try await akEquivalenceSession(transport)
        let context = akEquivalenceContext(session)
        let page = AKPlayerProfileController(context: context, accountId: "fixture-player-1", displayName: nil)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akEquivalenceView(page.view, "fst.player.rank-history.Solo_Guitar") != nil }
        let history = try #require(akEquivalenceView(page.view, "fst.player.rank-history.Solo_Guitar") as? AKProfileHistory)
        let latest = try #require(akJourneyAX(history).first { $0.id == "fst.player.rank-history.Solo_Guitar.2026-09-27" })
        #expect(latest.role == "AXStaticText" && latest.value.contains("Rank 4") && latest.value.contains(89_400_000.formatted()))
        let paths = await transport.requests()
        #expect(paths.contains("/api/rankings/Solo_Guitar/fixture-player-1/history"))
        #expect(!paths.contains { $0.contains("/stats") })
        #expect(page.quickLinks?.sections.contains { $0.id == "rank-history:Solo_Guitar" } == true)
        let bitmap = try nativeHostedImage(history)
        let pixels = nativeHostedControlPixels(bitmap)
        #expect(pixels.selected > 15 && pixels.bright > 15 && nativeHostedStatusPixels(bitmap).green > 15)
        let chart = try #require(akEquivalenceView(page.view, "fst.player.rank-history.Solo_Guitar"))
        #expect(chart.bounds.width > 300 && chart.bounds.height >= 180)

        let unranked = AKPlayerProfileController(context: context, accountId: "fixture-rank-unranked", displayName: nil)
        let unrankedWindow = akJourneyWindow(unranked, size: CGSize(width: 900, height: 750))
        defer { unrankedWindow.close() }
        try await akJourneyAwait { akEquivalenceView(unranked.view, "fst.player.global-rank.Solo_Guitar.unranked") != nil }
        #expect(akEquivalenceView(unranked.view, "fst.player.rank-history.Solo_Guitar") == nil)
        #expect(akEquivalenceView(unranked.view, "fst.player.instrument.Solo_Guitar") != nil)
        #expect(unranked.quickLinks?.sections.contains { $0.id == "rank-history:Solo_Guitar" } == false)
        let unrankedPaths = await transport.requests()
        #expect(unrankedPaths.contains("/api/rankings/Solo_Guitar/fixture-rank-unranked/history"))
    }

    @Test func perChartFailuresRetryIntoDistinctReplacementDataWithNativeAX() async throws {
        let account = "fixture-player-1"
        let rank = akEquivalenceRank(account), history = akEquivalenceHistory(account)
        let transport = AKEquivalenceTransport()
        await transport.fail(rank)
        await transport.fail(history)
        let page = AKPlayerProfileController(context: akEquivalenceContext(try await akEquivalenceSession(transport)),
                                              accountId: account, displayName: nil, textScale: 1.75)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait {
            akEquivalenceView(page.view, "fst.player.global-rank.Solo_Guitar.error") != nil
                && akEquivalenceView(page.view, "fst.player.rank-history.Solo_Guitar.error") != nil
        }
        let nodes = akJourneyAX(page.view)
        let heading = try akEquivalenceIndex(nodes, "fst.player.instrument.Solo_Guitar.heading")
        let historyError = try akEquivalenceIndex(nodes, "fst.player.rank-history.Solo_Guitar.error")
        let rankError = try akEquivalenceIndex(nodes, "fst.player.global-rank.Solo_Guitar.error")
        #expect(heading < historyError && historyError < rankError)
        #expect(nodes.filter { $0.id == "fst.status.retry" && $0.name == "Retry" && $0.role == "AXButton" && $0.enabled }.count == 2)
        #expect(akEquivalenceText(try #require(akEquivalenceView(page.view, "fst.player.rank-history.Solo_Guitar.error"))).contains("Rank History unavailable"))
        #expect(akEquivalenceText(try #require(akEquivalenceView(page.view, "fst.player.global-rank.Solo_Guitar.error"))).contains("Global rank unavailable"))
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.player.stat.Solo_Guitar.global-rank" && $0.value == "—" })
        #expect(akEquivalenceView(page.view, "fst.player.rank-history.Solo_Guitar") == nil)

        await transport.hold(rank)
        await transport.hold(history)
        defer { Task { await transport.release(rank); await transport.release(history) } }
        try akJourneyPress(akEquivalenceRetry(page, "fst.player.global-rank.Solo_Guitar.error"))
        try await akEquivalenceWait(transport, rank, 2)
        #expect(akEquivalenceView(page.view, "fst.player.global-rank.Solo_Guitar.loading") != nil)
        #expect(akEquivalenceView(page.view, "fst.player.rank-history.Solo_Guitar.error") != nil)
        try akJourneyPress(akEquivalenceRetry(page, "fst.player.rank-history.Solo_Guitar.error"))
        try await akEquivalenceWait(transport, history, 2)
        #expect(akEquivalenceView(page.view, "fst.player.rank-history.Solo_Guitar.loading") != nil)
        #expect(akEquivalenceView(page.view, "fst.player.global-rank.Solo_Guitar.loading") != nil)
        #expect(akJourneyAX(page.view).contains { $0.name == "Loading Lead Rank History" && $0.role == "AXBusyIndicator" })

        await transport.recover(rank)
        await transport.recover(history)
        await transport.replace(rank, rank: 2)
        await transport.replace(history, rank: 7)
        await transport.release(rank)
        await transport.release(history)
        try await akJourneyAwait {
            akJourneyAX(page.view).contains { $0.id == "fst.player.stat.Solo_Guitar.global-rank" && $0.value == "#2" }
                && akJourneyAX(page.view).contains { $0.id == "fst.player.rank-history.Solo_Guitar.latest" && $0.name.contains("global rank 7") }
        }
        let replaced = akJourneyAX(page.view)
        #expect(replaced.contains { $0.id == "fst.player.rank-history.Solo_Guitar.2026-09-27" && $0.value.contains("Rank 7") })
        #expect(replaced.contains { $0.id == "fst.player.rank-history.Solo_Guitar.latest" && $0.name.contains("global rank 7") })
        let latest = try #require(qzNativeControl("fst.player.rank-history.Solo_Guitar.latest", in: page.view) as? NSTextField)
        #expect(latest.font?.pointSize ?? 0 > NSFont.preferredFont(forTextStyle: .title3).pointSize)
        #expect(!replaced.contains { $0.id == "fst.player.global-rank.Solo_Guitar.error" || $0.id == "fst.player.rank-history.Solo_Guitar.error" })
        #expect(page.quickLinks?.sections.contains { $0.id == "rank-history:Solo_Guitar" } == true)
        #expect(await transport.count(rank) == 2)
        #expect(await transport.count(history) == 2)
    }

    @Test(arguments: [false, true])
    func perChartFailuresAreIndependentAndCanFailAgain(historyFails: Bool) async throws {
        let account = "fixture-player-1"
        let failed = historyFails ? akEquivalenceHistory(account) : akEquivalenceRank(account)
        let untouched = historyFails ? akEquivalenceRank(account) : akEquivalenceHistory(account)
        let failedID = historyFails ? "fst.player.rank-history.Solo_Guitar.error" : "fst.player.global-rank.Solo_Guitar.error"
        let untouchedID = historyFails ? "fst.player.global-rank.Solo_Guitar.available" : "fst.player.rank-history.Solo_Guitar"
        let transport = AKEquivalenceTransport()
        await transport.fail(failed)
        let page = AKPlayerProfileController(context: akEquivalenceContext(try await akEquivalenceSession(transport)),
                                              accountId: account, displayName: nil)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akEquivalenceView(page.view, failedID) != nil && akEquivalenceView(page.view, untouchedID) != nil }
        let untouchedNode = try #require(akJourneyAX(page.view).first {
            $0.id == (historyFails ? "fst.player.stat.Solo_Guitar.global-rank" : "fst.player.rank-history.Solo_Guitar.latest")
        })
        if historyFails { #expect(untouchedNode.value == "#1") }
        else { #expect(untouchedNode.name == "Latest global rank 4 of 506, total score 89,400,000") }
        #expect(akJourneyAX(page.view).filter { $0.id == "fst.status.retry" && $0.enabled }.count == 1)
        try akJourneyPress(akEquivalenceRetry(page, failedID))
        try await akEquivalenceWait(transport, failed, 2)
        try await akJourneyAwait { akEquivalenceView(page.view, failedID) != nil }
        #expect(akEquivalenceView(page.view, untouchedID) != nil)
        #expect(await transport.count(failed) == 2)
        #expect(await transport.count(untouched) == 1)
        await transport.recover(failed)
        try akJourneyPress(akEquivalenceRetry(page, failedID))
        let recoveredID = historyFails ? "fst.player.rank-history.Solo_Guitar.latest" : "fst.player.global-rank.Solo_Guitar.available"
        try await akJourneyAwait { akEquivalenceView(page.view, recoveredID) != nil && akEquivalenceView(page.view, untouchedID) != nil }
        #expect(akEquivalenceView(page.view, failedID) == nil)
        #expect(await transport.count(failed) == 3)
        #expect(await transport.count(untouched) == 1)
    }

    @Test func statisticsAccountSwitchDiscardsOldChartWorkAndKeepsReplacement() async throws {
        let old = "fixture-player-1", next = "fixture-player-2"
        let rank = akEquivalenceRank(old), history = akEquivalenceHistory(old)
        let nextRank = akEquivalenceRank(next), nextHistory = akEquivalenceHistory(next)
        let transport = AKEquivalenceTransport()
        await transport.fail(rank)
        await transport.fail(history)
        let session = try await akEquivalenceSession(transport, selected: true)
        let page = AKPlayerProfileController(context: akEquivalenceContext(session), accountId: nil, displayName: nil, statistics: true)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait {
            akEquivalenceView(page.view, "fst.player.global-rank.Solo_Guitar.error") != nil
                && akEquivalenceView(page.view, "fst.player.rank-history.Solo_Guitar.error") != nil
        }
        await transport.hold(rank)
        await transport.hold(history)
        await transport.hold(nextRank)
        await transport.hold(nextHistory)
        defer { Task {
            await transport.release(rank); await transport.release(history)
            await transport.release(nextRank); await transport.release(nextHistory)
        } }
        try akJourneyPress(akEquivalenceRetry(page, "fst.player.global-rank.Solo_Guitar.error"))
        try akJourneyPress(akEquivalenceRetry(page, "fst.player.rank-history.Solo_Guitar.error"))
        try await akEquivalenceWait(transport, rank, 2)
        try await akEquivalenceWait(transport, history, 2)

        let replacement = try await session.viewPlayer(accountId: next)
        try session.selectPlayer(PlayerSearchResult(accountId: next, displayName: "Fixture Player 2"), from: replacement)
        try await akEquivalenceWait(transport, nextRank, 1)
        try await akEquivalenceWait(transport, nextHistory, 1)
        #expect(akEquivalenceView(page.view, "fst.player.loading") != nil)
        #expect(akEquivalenceView(page.view, "fst.player.global-rank.Solo_Guitar.error") == nil)
        #expect(akEquivalenceView(page.view, "fst.player.rank-history.Solo_Guitar.error") == nil)
        await transport.recover(rank)
        await transport.replace(rank, rank: 9)
        await transport.release(rank)
        await transport.release(history)
        await transport.release(nextRank)
        await transport.release(nextHistory)
        try await akEquivalenceWait(transport, rank, 2, finished: true)
        try await akEquivalenceWait(transport, history, 2, finished: true)
        try await akJourneyAwait {
            akJourneyAX(page.view).contains { $0.id == "fst.player.stat.Solo_Guitar.global-rank" && $0.value == "#2" }
                && akJourneyAX(page.view).contains { $0.id == "fst.player.rank-history.Solo_Guitar.latest" && $0.name.contains("global rank 4") }
        }
        #expect(session.selectedPlayer?.accountId == next)
        #expect(page.title == "Fixture Player 2")
        #expect(akEquivalenceView(page.view, "fst.player.global-rank.Solo_Guitar.error") == nil)
        #expect(akEquivalenceView(page.view, "fst.player.rank-history.Solo_Guitar.error") == nil)
        #expect(!akJourneyAX(page.view).contains { $0.id == "fst.player.stat.Solo_Guitar.global-rank" && $0.value == "#9" })
    }

    @Test func routeReplacementDiscardsOldChartWorkWithoutChangingTheNewProfile() async throws {
        let old = "fixture-player-1", next = "fixture-player-2"
        let rank = akEquivalenceRank(old), history = akEquivalenceHistory(old)
        let nextRank = akEquivalenceRank(next), nextHistory = akEquivalenceHistory(next)
        let transport = AKEquivalenceTransport()
        await transport.fail(rank)
        await transport.fail(history)
        let session = try await akEquivalenceSession(transport)
        let model = MacAppModel(session: session, storage: nil, initial: .songs)
        let context = AKContext(model: model, navigator: nil, section: .songs)
        let stack = AKSectionStack(section: .songs, context: context, rootFactory: { _, _ in NSViewController() })
        let window = akJourneyWindow(stack, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        model.navigation.push(.player(accountId: old, displayName: "Fixture Player 1"))
        stack.apply(width: 900)
        let previous = try #require(stack.top as? AKPlayerProfileController)
        try await akJourneyAwait {
            akEquivalenceView(previous.view, "fst.player.global-rank.Solo_Guitar.error") != nil
                && akEquivalenceView(previous.view, "fst.player.rank-history.Solo_Guitar.error") != nil
        }
        await transport.hold(rank)
        await transport.hold(history)
        defer { Task { await transport.release(rank); await transport.release(history) } }
        try akJourneyPress(akEquivalenceRetry(previous, "fst.player.global-rank.Solo_Guitar.error"))
        try akJourneyPress(akEquivalenceRetry(previous, "fst.player.rank-history.Solo_Guitar.error"))
        try await akEquivalenceWait(transport, rank, 2)
        try await akEquivalenceWait(transport, history, 2)

        model.navigation.goBack()
        model.navigation.push(.player(accountId: next, displayName: "Fixture Player 2"))
        stack.apply(width: 900)
        let current = try #require(stack.top as? AKPlayerProfileController)
        #expect(current !== previous)
        #expect(previous.view.superview == nil)
        previous.viewDidDisappear()
        try await akJourneyAwait {
            akJourneyAX(current.view).contains { $0.id == "fst.player.stat.Solo_Guitar.global-rank" && $0.value == "#2" }
                && akJourneyAX(current.view).contains { $0.id == "fst.player.rank-history.Solo_Guitar.latest" && $0.name.contains("global rank 4") }
        }
        await transport.recover(history)
        await transport.replace(history, rank: 9)
        await transport.release(rank)
        await transport.release(history)
        try await akEquivalenceWait(transport, rank, 2, finished: true)
        try await akEquivalenceWait(transport, history, 2, finished: true)
        await Task.yield()
        #expect(current.title == "Fixture Player 2")
        #expect(akJourneyAX(current.view).contains { $0.id == "fst.player.stat.Solo_Guitar.global-rank" && $0.value == "#2" })
        #expect(akJourneyAX(current.view).contains { $0.id == "fst.player.rank-history.Solo_Guitar.latest" && $0.name.contains("global rank 4") })
        #expect(!akJourneyAX(current.view).contains { $0.id == "fst.player.rank-history.Solo_Guitar.latest" && $0.name.contains("global rank 9") })
        #expect(akEquivalenceView(previous.view, "fst.player.global-rank.Solo_Guitar.loading") != nil)
        #expect(akEquivalenceView(previous.view, "fst.player.rank-history.Solo_Guitar.loading") != nil)
        #expect(await transport.count(nextRank) == 1)
        #expect(await transport.count(nextHistory) == 1)
    }

    @Test(arguments: [CGFloat(270), 480])
    func nativeProfileDateLabelsCentreUnderTheirBars(width: CGFloat) throws {
        let chart = AKProfileHistory(points: [
            .init(date: "2026-09-25", rank: 3, value: 80_000, total: 10),
            .init(date: "2026-09-26", rank: 2, value: 90_000, total: 10),
        ], identifier: "fst.test.equivalence.axis")
        let window = nativeHostedWindow(chart, size: CGSize(width: width, height: 220))
        defer { window.close() }
        chart.layoutSubtreeIfNeeded()
        let image = try nativeHostedImage(chart)
        let data = NSBitmapImageRep(cgImage: image)
        let scale = CGFloat(image.width) / width
        func rgb(_ x: Int, _ y: Int) -> (CGFloat, CGFloat, CGFloat)? {
            guard let color = data.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return nil }
            return (color.redComponent, color.greenComponent, color.blueComponent)
        }
        func centers(_ match: (Int, Int) -> Bool, from start: Int, to end: Int) -> [CGFloat] {
            var hits: [Int] = []
            for x in 0..<image.width where (start..<end).contains(where: { match(x, $0) }) { hits.append(x) }
            var result: [CGFloat] = []
            var run: [Int] = []
            for x in hits {
                if let last = run.last, x - last > 6 {
                    if let first = run.first { result.append(CGFloat(first + last) / 2) }
                    run = []
                }
                run.append(x)
            }
            if let first = run.first, let last = run.last { result.append(CGFloat(first + last) / 2) }
            return result
        }
        let lower = Int(chart.chartPlotFrame.midY * scale)
        let upper = Int(chart.chartPlotFrame.maxY * scale)
        let dateFrames = chart.chartDateLabels.map(\.frame)
        try #require(dateFrames.count == 2)
        let bar = centers({ x, y in
            guard let c = rgb(x, y) else { return false }
            return c.1 > c.0 * 1.12 && c.1 > c.2 * 1.15 && c.1 > 0.3
        }, from: lower, to: upper)
        let labels = centers({ x, y in
            guard let c = rgb(x, y) else { return false }
            return min(c.0, c.1, c.2) > 0.32 && max(c.0, c.1, c.2) - min(c.0, c.1, c.2) < 0.09
        }, from: Int(dateFrames[0].minY * scale), to: Int(dateFrames[0].maxY * scale))
        #expect(bar.count == 2 && labels.count == 2, "\(width): bars \(bar), labels \(labels)")
        for (bar, label) in zip(bar, labels) { #expect(abs(bar - label) <= 4 * scale, "\(width): \(bar) vs \(label)") }
    }

    @Test func profilePercentileRowsUseNativeNamesAndHideEmptyBuckets() async throws {
        let transport = AKEquivalenceTransport(emptyBuckets: true, threeBuckets: true)
        let session = try await akEquivalenceSession(transport)
        let context = akEquivalenceContext(session)
        let page = AKPlayerProfileController(context: context, accountId: "fixture-player-2", displayName: nil)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akEquivalenceView(page.view, "fst.player.percentiles.Solo_Guitar") != nil }
        let nodes = akJourneyAX(page.view)
        let section = try #require(akEquivalenceView(page.view, "fst.player.percentiles.Solo_Guitar"))
        let rows = akJourneyAX(section).filter { $0.id.hasPrefix("fst.player.percentile-row.") }
        #expect(rows.count == 3)
        let indexes = try [1, 10, 50].map { try akEquivalenceIndex(nodes, "fst.player.percentile-row.Solo_Guitar.\($0)") }
        #expect(indexes == indexes.sorted())
        for (index, band) in zip(indexes, [1, 10, 50]) {
            #expect(nodes[index].name == "Top \(band)%")
            #expect(nodes[index].value == "1 song")
            #expect(nodes[index].role == "AXStaticText")
            let row = try #require(akEquivalenceView(section, nodes[index].id))
            #expect(row.accessibilityHelp()?.isEmpty != false)
        }
        #expect(nodes.contains { $0.id == "fst.player.percentiles.Solo_Guitar.heading" && $0.role == "AXHeading" })

        let empty = AKPlayerProfileController(context: context, accountId: "fixture-rank-unranked", displayName: nil)
        let emptyWindow = akJourneyWindow(empty, size: CGSize(width: 900, height: 750))
        defer { emptyWindow.close() }
        try await akJourneyAwait { akEquivalenceView(empty.view, "fst.player.global-rank.Solo_Guitar.unranked") != nil }
        #expect(akEquivalenceView(empty.view, "fst.player.percentiles.Solo_Guitar") == nil)
        #expect(!akJourneyAX(empty.view).contains { $0.id.hasPrefix("fst.player.percentile-row.") })
    }

    @Test func linkedPercentileRowsExposeDistinctNativeNamesValuesAndHints() async throws {
        let suite = "fst.tests.ak-linked-percentile.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let navigator = AKStateNavigator()
        let session = try await akEquivalenceSession()
        let context = akEquivalenceContext(session, navigator: navigator)
        context.visibleInstruments = [.lead]
        let page = AKPlayerProfileController(context: context, accountId: "fixture-player-1", displayName: nil, settings: defaults)
        let window = akJourneyWindow(page, size: CGSize(width: 420, height: 750))
        defer { window.close() }
        let id = "fst.player.percentile-row.Solo_Guitar.4"
        try await akJourneyAwait { akEquivalenceView(page.view, id) != nil }
        let row = try #require(akEquivalenceView(page.view, id) as? NSButton)
        let node = try #require(akJourneyAX(page.view).first { $0.id == id })
        #expect(node.role == "AXButton" && node.enabled)
        #expect(node.name == "Top 4%" && node.value == "2 songs")
        #expect(row.accessibilityLabel() == "Top 4%")
        #expect(row.accessibilityValue() as? String == "2 songs")
        #expect(row.accessibilityHelp() == "Shows these songs in Songs")
        #expect(row.title == "Top 4% · 2 songs")
        #expect(row.accessibilityPerformPress())
        #expect(session.selectedPlayer?.accountId == "fixture-player-1")
        #expect(SongsPresetStore.load(from: defaults, instrument: nil).playerFilter.isActive)
    }

    @Test func nativeStatGridDistinguishesLinkedPlainAndPlaceholderTiles() throws {
        var followed: [PlayerStatLink] = []
        let grid = AKProfileUI.tiles([
            StatTile(id: "linked", label: "Songs Played", value: "412", link: .songs(.overall(.hasScores, visible: [.lead]))),
            StatTile(id: "plain", label: "Avg Stars", value: "6", goldStars: true),
            StatTile(id: "gold-count", label: "Gold Stars", value: "301"),
            StatTile(id: "loading", label: "Global Rank", value: "#0,000", isPlaceholder: true),
        ], prefix: "fst.test.equivalence", scope: "overview") { followed.append($0) }
        let window = nativeHostedWindow(grid, size: CGSize(width: 420, height: 180))
        defer { window.close() }
        let linked = try #require(akEquivalenceView(grid, "fst.test.equivalence.overview.linked") as? NSButton)
        let plain = try #require(akEquivalenceView(grid, "fst.test.equivalence.overview.plain"))
        let goldCount = try #require(akEquivalenceView(grid, "fst.test.equivalence.overview.gold-count"))
        let placeholder = try #require(akEquivalenceView(grid, "fst.test.equivalence.overview.loading"))
        #expect(linked.accessibilityRole() == .button && linked.accessibilityValue() as? String == "412")
        #expect(linked.accessibilityPerformPress())
        #expect(followed == [.songs(.overall(.hasScores, visible: [.lead]))])
        #expect(plain.accessibilityRole() == .staticText && plain.accessibilityValue() as? String == "5 gold stars")
        #expect(plain.accessibilityLabel() == "Avg Stars" && !(plain is NSButton))
        #expect(goldCount.accessibilityLabel() == "Gold Stars" && goldCount.accessibilityValue() as? String == "301")
        #expect(placeholder.accessibilityRole() == .staticText && placeholder.accessibilityLabel() == "Global Rank")
        #expect(placeholder.accessibilityValue() as? String == "Loading")
        let rating = try #require(akEquivalenceView(plain, "fst.test.equivalence.overview.plain.stars") as? AKStarRating)
        let gold = try #require(StarRating.image(gold: true)?.tiffRepresentation)
        #expect(rating.arrangedSubviews.count == 5)
        #expect(rating.arrangedSubviews.allSatisfy { ($0 as? NSImageView)?.image?.tiffRepresentation == gold })
        #expect(!rating.isAccessibilityElement())
        #expect(akEquivalenceText(placeholder).count == 2)
    }

    @Test(arguments: [CGFloat(420), 900])
    func nativeBandGroupsKeepOneHeadingAndDoNotRepeatTheirChipOnRows(width: CGFloat) async throws {
        let session = try await akEquivalenceSession()
        let page = AKPlayerProfileController(context: akEquivalenceContext(session), accountId: "fixture-player-1", displayName: nil)
        let window = akJourneyWindow(page, size: CGSize(width: width, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akEquivalenceView(page.view, "fst.player.bands.group.quads") != nil }
        let nodes = akJourneyAX(page.view)
        for (key, label) in [("duos", "Duos"), ("trios", "Trios"), ("quads", "Quads")] {
            let heading = try akEquivalenceIndex(nodes, "fst.player.bands.group.\(key).heading")
            #expect(nodes.filter { $0.id == "fst.player.bands.group.\(key).heading" }.count == 1)
            #expect(nodes[heading].name == label && nodes[heading].role == "AXHeading")
        }
        let duos = try #require(nodes.first { $0.id == "fst.player.bands.view-all.duos" })
        let trios = try #require(nodes.first { $0.id == "fst.player.bands.view-all.trios" })
        #expect(duos.name == "View All Bands (18), Duos")
        #expect(trios.name == "View All Bands (8), Trios")
        let rows = akEquivalenceRows(page.view)
        #expect(rows.count == 16)
        #expect(rows.allSatisfy { row in
            let name = row.accessibilityLabel() ?? ""
            return !name.isEmpty && !name.contains("Duos") && !name.contains("Trios") && !name.contains("Quads")
        })
        #expect(nodes.filter { $0.id.hasPrefix("fst.player.bands.row.") }.allSatisfy { $0.role == "AXButton" && $0.value == "12 songs together" })
        #expect(rows.allSatisfy { $0.frame.height >= 48 && $0.frame.width >= 200 })
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func nativeBandLoadingAndRetryKeepTheirAXStopsInOrder(scale: CGFloat) async throws {
        let transport = AKEquivalenceTransport()
        await transport.holdBands()
        defer { Task { await transport.releaseBands() } }
        let session = try await akEquivalenceSession(transport)
        let page = AKPlayerProfileController(context: akEquivalenceContext(session), accountId: "fixture-player-1",
                                              displayName: nil, textScale: scale)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akEquivalenceView(page.view, "fst.player.bands.loading") != nil }
        let loading = try #require(akEquivalenceView(page.view, "fst.player.bands.loading"))
        let nodes = akJourneyAX(page.view, includeSubviews: false)
        let heading = try akEquivalenceIndex(nodes, "fst.player.bands.heading")
        let link = try akEquivalenceIndex(nodes, "fst.player.bands-link")
        let spinner = try #require(akEquivalenceSpinners(loading).first)
        let loadingIndex = try #require(nodes.firstIndex { $0.isElement && $0.name == "Loading bands" })
        #expect(nodes[heading].isElement && nodes[link].isElement)
        #expect(heading < link && link < loadingIndex)
        let bandHeading = try #require(akEquivalenceView(page.view, "fst.player.bands.heading") as? NSTextField)
        if scale > 1 { #expect(bandHeading.font?.pointSize ?? 0 > NSFont.preferredFont(forTextStyle: .title2).pointSize) }
        #expect(spinner.accessibilityLabel() == "Loading bands" && spinner.isIndeterminate)
        #expect(akEquivalenceSpinners(page.view).filter { $0.accessibilityLabel() == "Loading bands" }.count == 1)
        await transport.releaseBands(fail: true)
        try await akJourneyAwait { akEquivalenceView(page.view, "fst.player.bands.error") != nil }
        let failure = try #require(akEquivalenceView(page.view, "fst.player.bands.error"))
        let failedNodes = akJourneyAX(page.view, includeSubviews: false)
        let retry = try akEquivalenceRetry(page, "fst.player.bands.error")
        #expect(akEquivalenceText(failure).contains("Bands unavailable"))
        let local = akJourneyAX(failure, includeSubviews: false)
        let message = try #require(local.firstIndex { $0.isElement && $0.role == "AXHeading" && $0.name == "Bands unavailable" })
        let retryIndex = try #require(local.firstIndex { $0.isElement && $0.id == "fst.status.retry" && $0.role == "AXButton" && $0.name == "Retry" })
        #expect(message < retryIndex && local.filter { $0.id == "fst.status.retry" }.count == 1)
        #expect(!akEquivalenceSpinners(page.view).contains { !$0.isHiddenOrHasHiddenAncestor && $0.accessibilityLabel() == "Loading bands" })
        let bandSection = try #require(akEquivalenceView(page.view, "fst.player.bands"))
        let sectionNodes = akJourneyAX(bandSection, includeSubviews: false).filter(\.isElement)
        let sectionHeading = try akEquivalenceIndex(sectionNodes, "fst.player.bands.heading")
        let sectionLink = try akEquivalenceIndex(sectionNodes, "fst.player.bands-link")
        let sectionFailure = try akEquivalenceIndex(sectionNodes, "fst.status.title")
        let sectionRetry = try akEquivalenceIndex(sectionNodes, "fst.status.retry")
        #expect(sectionHeading < sectionLink && sectionLink < sectionFailure && sectionFailure < sectionRetry)
        let failedElements = failedNodes.filter(\.isElement)
        let failedHeading = try akEquivalenceIndex(failedElements, "fst.player.bands.heading")
        let failedLink = try akEquivalenceIndex(failedElements, "fst.player.bands-link")
        let failedError = try akEquivalenceIndex(failedElements, "fst.status.title")
        #expect(failedHeading < failedLink && failedLink < failedError)
        #expect(failedNodes.filter { $0.id == "fst.status.retry" && $0.name == "Retry" }.count == 1)
        #expect(retry.frame.width >= 20 && retry.frame.height >= 20)
        let rank = akEquivalenceRank("fixture-player-1"), history = akEquivalenceHistory("fixture-player-1")
        let initialRank = await transport.count(rank), initialHistory = await transport.count(history)
        #expect(initialRank == 1 && initialHistory == 1)
        await transport.holdBands()
        var retried = false
        let waiter = Task { @MainActor in
            await transport.waitForBands(2)
            retried = true
        }
        defer {
            waiter.cancel()
            Task { await transport.cancelBandWaiters() }
        }
        try akJourneyPress(retry)
        try await akJourneyAwait { retried }
        #expect(akEquivalenceView(page.view, "fst.player.bands.loading") != nil)
        #expect(akEquivalenceSpinners(page.view).filter { $0.accessibilityLabel() == "Loading bands" }.count == 1)
        #expect(akEquivalenceView(page.view, "fst.player.bands.error") == nil)
        #expect(await transport.count(rank) == initialRank)
        #expect(await transport.count(history) == initialHistory)
        await transport.releaseBands()
        try await akJourneyAwait { akEquivalenceView(page.view, "fst.player.bands.group.quads") != nil }
        #expect(akEquivalenceView(page.view, "fst.player.bands.loading") == nil)
        #expect(akEquivalenceView(page.view, "fst.player.bands.error") == nil)
        let loaded = akJourneyAX(page.view, includeSubviews: false).filter(\.isElement)
        let headings = try ["duos", "trios", "quads"].map { try akEquivalenceIndex(loaded, "fst.player.bands.group.\($0).heading") }
        #expect(headings == headings.sorted())
        let loadedLink = try akEquivalenceIndex(loaded, "fst.player.bands-link")
        #expect(loadedLink < headings[0])
        #expect(!loaded.contains { $0.id == "fst.status.retry" && $0.name == "Retry" })
    }

    @Test func emptyNativeBandGroupsAreSingleStaticStops() async throws {
        let session = try await akEquivalenceSession()
        let page = AKPlayerProfileController(context: akEquivalenceContext(session), accountId: "fixture-player-2", displayName: nil)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akEquivalenceView(page.view, "fst.player.bands.empty.quads") != nil }
        let nodes = akJourneyAX(page.view)
        for key in ["duos", "trios", "quads"] {
            let heading = try akEquivalenceIndex(nodes, "fst.player.bands.group.\(key).heading")
            let empty = try akEquivalenceIndex(nodes, "fst.player.bands.empty.\(key)")
            #expect(heading < empty && nodes[empty].role == "AXStaticText")
            #expect(nodes[empty].name == "No Bands Yet, Band lineups will appear here once this player posts band scores.")
            #expect(nodes.filter { $0.id == "fst.player.bands.empty.\(key)" }.count == 1)
            #expect(akEquivalenceView(page.view, "fst.player.bands.view-all.\(key)") == nil)
        }
        #expect(!nodes.contains { $0.id.hasPrefix("fst.player.bands.row.") })
    }

    @Test(arguments: [1.0, 1.75])
    func nativeSongBoardKeepsPlayerAndOtherRowsInRankOrder(scale: Double) throws {
        let table = AKRankingTable(identifier: "fst.song-leaderboard.rows", title: "Fixture Pulse", textScale: scale, reduceMotion: { true })
        let window = nativeHostedWindow(table, size: CGSize(width: 440, height: 500))
        defer { window.close() }
        let payload = try spotlightFixtureLeaderboard(spotlightRank: 3)
        let entries = Array(payload.leaderboard.entries.prefix(6))
        try #require(entries.count == 6)
        var activated = 0
        table.setRows(entries.map { AKRankingRow.score($0, selected: $0.rank == 3) { activated += 1 } })
        table.layoutSubtreeIfNeeded()
        let rows = try entries.indices.map { try #require(table.tableView(table, viewFor: nil, row: $0)) }
        #expect(rows.map { $0.accessibilityIdentifier() } == entries.map { "fst.song-leaderboard.row.\($0.accountId)" })
        #expect(rows[2].accessibilityLabel() == "Your rank, 3rd, Row 3, 98,997")
        #expect(rows[0].accessibilityLabel() == "1st, Row 1, 98,999")
        #expect(rows[1].accessibilityLabel() == "2nd, Row 2, 98,998")
        #expect(rows.allSatisfy { $0.accessibilityRole() == .button && $0.isAccessibilityEnabled() })
        #expect(rows.allSatisfy { $0.layer?.animation(forKey: AKNativeEntrance.key) == nil && $0.layer?.opacity == 1 })
        #expect(entries.indices.allSatisfy { table.tableView(table, heightOfRow: $0) >= 44 })
        #expect(rows[2].accessibilityPerformPress() && activated == 1)
    }

    @Test func realSongBoardReadsTheSelectedPlayerInItsRankedSlot() async throws {
        let transport = AKEquivalenceTransport(board: true)
        let session = try await akEquivalenceSession(transport, selected: true)
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: .songs)
        let page = AKSongLeaderboardViewController(context: context, song: try spotlightFixtureSong(), instrument: .lead, page: 1, focus: false)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        let ids = (1...6).map { $0 == 3 ? "fst.song-leaderboard.row.fixture-player-1" : "fst.song-leaderboard.row.fixture-other-\($0)" }
        try await akJourneyAwait {
            page.table.rows.count == 6 && ids.allSatisfy { id in
                akJourneyAX(page.view).contains { $0.id == id && $0.role == "AXButton" && $0.enabled }
            }
        }
        let nodes = akJourneyAX(page.view)
        let indexes = try ids.map { try akEquivalenceIndex(nodes, $0) }
        #expect(indexes == indexes.sorted())
        #expect(nodes[indexes[2]].name == "Your rank, 3rd, Row 3, 98,997" && nodes[indexes[2]].role == "AXButton")
        #expect(nodes[indexes[0]].name == "1st, Row 1, 98,999" && !nodes[indexes[0]].name.contains("Your rank"))
        #expect(nodes[indexes[3]].name == "4th, Row 4, 98,996" && !nodes[indexes[3]].name.contains("Your rank"))
        #expect(indexes.allSatisfy { nodes[$0].enabled && nodes[$0].role == "AXButton" })
    }

    @Test(arguments: [
        (nil as Bool?, false, CGFloat(1)), (nil as Bool?, false, CGFloat(1.75)),
        (nil as Bool?, true, CGFloat(1)), (true as Bool?, false, CGFloat(1)),
    ])
    func realSongBoardEntranceHonorsSystemAndAppMotionAtEnlargedText(_ systemOverride: Bool?, _ app: Bool, _ scale: CGFloat) async throws {
        let transport = AKEquivalenceTransport(board: true)
        let session = try await akEquivalenceSession(transport, selected: true)
        let suite = "fst.tests.ak-profile-entrance.\(UUID())"
        let isolated = try #require(UserDefaults(suiteName: suite))
        defer { isolated.removePersistentDomain(forName: suite) }
        isolated.set(app, forKey: "fst.accessibility.reduceMotion")
        let system = systemOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let useDefaultPolicy = systemOverride == nil && !app
        let inputs = AKLayout.DisplayInputs(defaults: isolated)
        inputs.reduceMotion = system
        let reduced = useDefaultPolicy ? AKLayout.reduceMotion : system || app
        try await AKLayout.$displayInputs.withValue(useDefaultPolicy ? nil : inputs) {
            try await checkBoardEntrance(session: session, isolated: isolated, scale: scale, reduced: reduced)
        }
    }

    /// Inspect the board created with the default production motion reader.
    private func checkBoardEntrance(session: FestivalSession, isolated: UserDefaults, scale: CGFloat, reduced: Bool) async throws {
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: .songs)
        let song = try spotlightFixtureSong()
        let page = AKSongLeaderboardViewController(context: context, song: song, instrument: .lead,
                                                  page: 1, focus: false, settings: isolated, textScale: scale)
        let window = akJourneyWindow(page, size: CGSize(width: 440, height: 750))
        defer { window.close() }
        if !reduced {
            page.table.wantsLayer = true
            let clock = try #require(page.table.layer)
            clock.timeOffset = clock.convertTime(CACurrentMediaTime(), from: nil)
            clock.speed = 0
        }
        let ids = (1...6).map { $0 == 3 ? "fst.song-leaderboard.row.fixture-player-1" : "fst.song-leaderboard.row.fixture-other-\($0)" }
        var initialAX: [AKJourneyAXNode] = []
        try await akJourneyAwait {
            let ready = page.table.rows.count == 6 && ids.allSatisfy { id in
                page.table.rows.contains { $0.identifier == id } && akEquivalenceView(page.view, id) != nil
            }
            if ready && initialAX.isEmpty {
                initialAX = akJourneyAX(page.table, includeSubviews: false)
            }
            return ready
        }
        let rows = try (0..<6).map { try #require(page.table.view(atColumn: 0, row: $0, makeIfNecessary: true)) }
        #expect(rows.map { $0.accessibilityIdentifier() } == ids)
        #expect(rows[2].accessibilityLabel() == "Your rank, 3rd, Row 3, 98,997")
        #expect(rows[1].accessibilityLabel() == "2nd, Row 2, 98,998")
        #expect(rows[3].accessibilityLabel() == "4th, Row 4, 98,996")
        #expect(rows.allSatisfy { $0.accessibilityRole() == .button && $0.isAccessibilityEnabled() })
        #expect((0..<6).allSatisfy { page.table.tableView(page.table, heightOfRow: $0) >= 44 })
        if reduced {
            #expect(rows.allSatisfy { $0.layer?.animation(forKey: AKNativeEntrance.key) == nil && $0.layer?.opacity == 1 })
            #expect(ids.allSatisfy { id in initialAX.contains { $0.id == id && $0.isElement && $0.role == "AXButton" } })
        } else {
            #expect(ids.allSatisfy { id in !initialAX.contains { $0.id == id && $0.isElement } })
            let animations = try rows.map { try #require($0.layer?.animation(forKey: AKNativeEntrance.key)) }
            let times = animations.map(\.beginTime)
            #expect(animations.allSatisfy { $0.duration == FestivalFadeIn.duration })
            #expect((times.max() ?? 0) - (times.min() ?? 0) < FestivalFadeIn.staggerInterval)
        }
        try await akJourneyAwait { ids.allSatisfy { id in akJourneyAX(page.table, includeSubviews: false).contains { $0.id == id && $0.isElement } } }
        let nodes = akJourneyAX(page.table, includeSubviews: false).filter(\.isElement)
        let positions = try ids.map { try akEquivalenceIndex(nodes, $0) }
        #expect(positions == positions.sorted())
        #expect(nodes[positions[2]].name == "Your rank, 3rd, Row 3, 98,997")
        #expect(!nodes[positions[1]].name.contains("Your rank") && !nodes[positions[3]].name.contains("Your rank"))
    }

    @Test(arguments: [false, true])
    func nativeSongBoardCardEntranceSchedulesThePlayerWithItsNeighbors(reduced: Bool) throws {
        let table = AKRankingTable(identifier: "fst.song-leaderboard.rows", title: "Fixture Pulse", reduceMotion: { reduced })
        let scroll = NSScrollView(frame: CGRect(origin: .zero, size: CGSize(width: 440, height: 500)))
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        table.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        let controller = NSViewController()
        controller.view = scroll
        let window = akJourneyWindow(controller, size: CGSize(width: 440, height: 500))
        defer { window.close() }
        let payload = try spotlightFixtureLeaderboard(spotlightRank: 3)
        let entries = Array(payload.leaderboard.entries.prefix(4))
        try #require(entries.count == 4)
        table.setRows(entries.map { AKRankingRow.score($0, selected: $0.rank == 3) {} })
        scroll.layoutSubtreeIfNeeded()
        let rows = try entries.indices.map { try #require(table.view(atColumn: 0, row: $0, makeIfNecessary: true)) }
        #expect(rows[2].accessibilityLabel()?.hasPrefix("Your rank, 3rd") == true)
        if reduced {
            #expect(rows.allSatisfy { $0.layer?.animation(forKey: AKNativeEntrance.key) == nil && $0.layer?.opacity == 1 })
        } else {
            let animations = try rows.map { try #require($0.layer?.animation(forKey: AKNativeEntrance.key)) }
            #expect(animations.allSatisfy { $0.duration == FestivalFadeIn.duration })
            let times = animations.map(\.beginTime)
            #expect((times.max() ?? 0) - (times.min() ?? 0) < FestivalFadeIn.staggerInterval)
        }
    }
}
#endif
