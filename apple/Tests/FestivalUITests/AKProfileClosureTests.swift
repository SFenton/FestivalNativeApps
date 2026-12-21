#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Profile closure transport

private actor AKProfileClosureTransport: HTTPTransport {
    private let upstream = URLSessionHTTPTransport()
    private let paths = [
        "/api/rankings/bands/Band_Duets/fixture-team-1/history",
        "/api/rankings/bands/Band_Duets/fixture-team-1/songs",
    ]
    private var held: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var frozen = false
    private var requests: [String: Int] = [:]
    private var publications: [String: String] = [:]
    private var frozenPublications: [String: String] = [:]
    private var freezeWaiters: [CheckedContinuation<Void, Never>] = []

    func holdReads() {
        frozen = true
        for path in paths { held[path] = [] }
    }
    func releaseReads() {
        let pending = held.values.flatMap { $0 }
        held.removeAll()
        pending.forEach { $0.resume() }
    }
    func count(_ path: String) -> Int { requests[path, default: 0] }
    func publication(_ path: String) -> String? { publications[path] }
    func frozenPublication(_ path: String) -> String? { frozenPublications[path] }
    func awaitFreeze() async {
        guard frozenPublications.count < paths.count else { return }
        await withCheckedContinuation { freezeWaiters.append($0) }
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil else { throw FestivalAPIError.forbiddenRequestHeader }
        let path = url.path
        if paths.contains(path) {
            requests[path, default: 0] += 1
            if held[path] != nil {
                await withCheckedContinuation { held[path, default: []].append($0) }
            }
            if frozen {
                let publication = publications[path]
                if let publication { frozenPublications[path] = publication }
                if frozenPublications.count == paths.count {
                    let ready = freezeWaiters
                    freezeWaiters = []
                    ready.forEach { $0.resume() }
                }
                return HTTPResult(status: 503, data: Data(#"{"status":"fixture_failure"}"#.utf8),
                                  headers: ["X-FST-Publication-Id": publication ?? request.value(forHTTPHeaderField: "X-FST-Publication-Id") ?? "7",
                                            "X-FST-Public-Read-Freeze-Reason": "scrape", "Retry-After": "30"])
            }
        }
        let result = try await upstream.send(request)
        if paths.contains(path), let publication = result.header("X-FST-Publication-Id") {
            publications[path] = publication
        }
        return result
    }
}

@MainActor
private func akProfileClosureContext(_ session: FestivalSession, navigator: AKStateNavigator? = nil) -> AKContext {
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: .statistics)
    navigator?.context = context
    return context
}

@MainActor
private func akProfileClosureNode(_ root: NSView, _ id: String) -> AKJourneyAXNode? {
    akJourneyAX(root).first { $0.id == id }
}

@MainActor
private func akProfileClosureText(_ root: NSView) -> [String] {
    let own = (root as? NSTextField).map { [$0.stringValue] } ?? []
    return own + root.subviews.flatMap(akProfileClosureText)
}

@MainActor
private func akProfileClosureFields(_ root: NSView) -> [NSTextField] {
    let own = (root as? NSTextField).map { [$0] } ?? []
    return own + root.subviews.flatMap(akProfileClosureFields)
}

@MainActor
private func akProfileClosureBand(_ context: AKContext, settings: UserDefaults = .standard) -> AKBandDetailController {
    AKBandDetailController(context: context, bandId: "fixture-band-1", name: "Fixture Band",
                           bandType: "Band_Duets", teamKey: "fixture-team-1", settings: settings)
}

@MainActor
private func akProfileClosureRankTiles(_ band: AKBandDetailController) -> [String] {
    let prefix = "fst.band.stat.statistics."
    return akJourneyAX(band.view).map(\.id).filter { $0.hasPrefix(prefix) && $0.hasSuffix("-rank") }
        .map { String($0.dropFirst(prefix.count)) }
}

// MARK: - Native Profile closures

@MainActor
@Suite(.serialized)
struct AKProfileClosureTests {
    @Test func newlyVisiblePlayedInstrumentStartsHeldReadsAndHidingCancelsThem() async throws {
        let transport = AKBandsTransport()
        let account = "fixture-player-2"
        let rank = "/api/rankings/Solo_Drums/\(account)", history = "\(rank)/history"
        await transport.hold(rank)
        await transport.hold(history)
        defer { Task { await transport.release(rank); await transport.release(history) } }
        let session = try await akBandsSession(transport)
        let context = akProfileClosureContext(session)
        context.visibleInstruments = [.lead]
        let suite = "fst.tests.ak-profile-visible.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let page = AKPlayerProfileController(context: context, accountId: account, displayName: nil, settings: defaults)
        let window = akJourneyWindow(page, size: CGSize(width: 420, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akProfileClosureNode(page.view, "fst.player.global-rank.Solo_Guitar.available") != nil }
        #expect(await transport.count(rank) == 0)
        #expect(await transport.count(history) == 0)
        #expect(akProfileClosureNode(page.view, "fst.player.instrument.Solo_Drums") == nil)

        func visible(_ instruments: Set<Instrument>) {
            context.visibleInstruments = instruments
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        }
        visible([.lead, .drums])
        try await akBandsCount(transport, rank, atLeast: 1)
        try await akBandsCount(transport, history, atLeast: 1)
        #expect(akProfileClosureNode(page.view, "fst.player.global-rank.Solo_Drums.loading") != nil)
        #expect(akProfileClosureNode(page.view, "fst.player.rank-history.Solo_Drums.loading")?.name == "Loading Drums Rank History")
        #expect(akProfileClosureNode(page.view, "fst.player.global-rank.Solo_Guitar.available") != nil)
        visible([.lead, .drums])
        #expect(await transport.count(rank) == 1)
        #expect(await transport.count(history) == 1)

        visible([.lead])
        #expect(akProfileClosureNode(page.view, "fst.player.instrument.Solo_Drums") == nil)
        var budget = NativeHostedPollBudget(.seconds(3))
        while !budget.isExhausted {
            if await transport.cancellations(rank) > 0, await transport.cancellations(history) > 0 { break }
            try await budget.sleep(for: .milliseconds(20))
        }
        #expect(await transport.cancellations(rank) > 0)
        #expect(await transport.cancellations(history) > 0)
        visible([.lead, .drums])
        try await akBandsCount(transport, rank, atLeast: 2)
        try await akBandsCount(transport, history, atLeast: 2)
        await transport.release(rank)
        await transport.release(history)
        try await akJourneyAwait {
            akProfileClosureNode(page.view, "fst.player.global-rank.Solo_Drums.available") != nil
                && akProfileClosureNode(page.view, "fst.player.rank-history.Solo_Drums") != nil
        }
        let heading = try #require(qzNativeControl("fst.player.instrument.Solo_Drums.heading", in: page.view))
        #expect(heading.accessibilityRoleDescription() == "heading")
        #expect(akProfileClosureNode(page.view, "fst.player.rank-history.Solo_Drums.loading") == nil)
        #expect(await transport.count(rank) == 2)
        #expect(await transport.count(history) == 2)
        visible([.lead, .drums])
        #expect(await transport.count(rank) == 2)
        #expect(await transport.count(history) == 2)
    }

    @Test func interruptedProfileReadRestartsOnReturnAndRetainsSettledContent() async throws {
        let transport = AKBandsTransport()
        let path = "/api/player/fixture-player-1"
        await transport.hold(path)
        defer { Task { await transport.release(path) } }
        let page = AKPlayerProfileController(context: akProfileClosureContext(try await akBandsSession(transport)),
                                              accountId: "fixture-player-1", displayName: nil)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akBandsCount(transport, path, atLeast: 1)
        #expect(akProfileClosureNode(page.view, "fst.player.loading")?.name == "Loading Profile")
        page.viewDidDisappear()
        page.viewWillAppear()
        try await akBandsCount(transport, path, atLeast: 2)
        await transport.release(path)
        try await akJourneyAwait { akProfileClosureNode(page.view, "fst.player.available") != nil }
        let requests = await transport.count(path)
        page.viewDidDisappear()
        page.viewWillAppear()
        #expect(await transport.count(path) == requests)
        #expect(akProfileClosureNode(page.view, "fst.player.available") != nil)
        #expect(akProfileClosureNode(page.view, "fst.player.loading") == nil)
    }

    @Test(arguments: ["profile", "bands", "rank", "history"])
    func statisticsDeselectionImmediatelyCancelsEveryHeldRead(_ stage: String) async throws {
        let transport = AKBandsTransport()
        let account = "fixture-player-1"
        let path = switch stage {
        case "bands": "/api/player/\(account)/bands"
        case "rank": "/api/rankings/Solo_Guitar/\(account)"
        case "history": "/api/rankings/Solo_Guitar/\(account)/history"
        default: "/api/player/\(account)"
        }
        await transport.hold(path)
        defer { Task { await transport.release(path) } }
        let session = try await akBandsSession(transport, player: true)
        let page = AKPlayerProfileController(context: akProfileClosureContext(session), accountId: nil, displayName: nil,
                                              statistics: true)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akBandsCount(transport, path, atLeast: 1)
        if stage == "bands" { try await akJourneyAwait { akProfileClosureNode(page.view, "fst.player.bands.loading") != nil } }
        session.deselectPlayer()
        try await akJourneyAwait { akProfileClosureNode(page.view, "fst.statistics.empty") != nil }
        var budget = NativeHostedPollBudget(.seconds(3))
        while await transport.cancellations(path) == 0, !budget.isExhausted {
            try await budget.sleep(for: .milliseconds(20))
        }
        #expect(await transport.cancellations(path) > 0)
        #expect(akProfileClosureNode(page.view, "fst.player.available") == nil)
        #expect(akProfileClosureNode(page.view, "fst.statistics.choose-profile")?.role == "AXButton")
        await transport.release(path)
        try await Task.sleep(for: .milliseconds(100))
        #expect(akProfileClosureNode(page.view, "fst.statistics.empty") != nil)
        #expect(akProfileClosureNode(page.view, "fst.player.available") == nil)
    }

    @Test(arguments: [CGFloat(270), 480])
    func rankHistoryKeepsLatestAndCentredDatesAtAccessibilityText(width: CGFloat) throws {
        let chart = AKProfileHistory(points: [
            .init(date: "2026-09-25", rank: 3, value: 80_000, total: 10),
            .init(date: "2026-09-26", rank: 2, value: 90_000, total: 10),
        ], identifier: "fst.test.closure.history", textScale: 1.75)
        let window = nativeHostedWindow(chart, size: CGSize(width: width, height: 250))
        defer { window.close() }
        chart.layoutSubtreeIfNeeded()
        let summary = try #require(qzNativeControl("fst.test.closure.history.latest", in: chart) as? NSTextField)
        #expect(summary.stringValue.contains("Latest rank #2 of 10"))
        #expect(summary.stringValue.contains("Total Score 90,000"))
        #expect(summary.font?.pointSize ?? 0 > NSFont.preferredFont(forTextStyle: .title3).pointSize)
        let nodes = akJourneyAX(chart)
        let indexes = try ["fst.test.closure.history.latest", "fst.test.closure.history.2026-09-25",
                           "fst.test.closure.history.2026-09-26"].map { id in
            try #require(nodes.firstIndex { $0.id == id })
        }
        #expect(indexes == indexes.sorted())
        #expect(nodes[indexes[2]].value.contains("Rank 2 of 10"))
        #expect(nodes[indexes[2]].value.contains("90,000"))
        let bitmap = try nativeHostedImage(chart)
        let data = NSBitmapImageRep(cgImage: bitmap)
        let scale = CGFloat(bitmap.width) / width
        func green(_ x: Int, _ y: Int) -> Bool {
            guard let color = data.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.greenComponent > color.redComponent * 1.12 && color.greenComponent > color.blueComponent * 1.15 && color.greenComponent > 0.3
        }
        func gray(_ x: Int, _ y: Int) -> Bool {
            guard let color = data.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            let rgb = [color.redComponent, color.greenComponent, color.blueComponent]
            return (rgb.min() ?? 0) > 0.32 && (rgb.max() ?? 0) - (rgb.min() ?? 0) < 0.09
        }
        func centres(_ match: (Int, Int) -> Bool, from: Int, to: Int) -> [CGFloat] {
            var groups: [[Int]] = []
            for x in 0..<bitmap.width where (from..<to).contains(where: { match(x, $0) }) {
                if let last = groups.last?.last, x - last <= 6 { groups[groups.count - 1].append(x) }
                else { groups.append([x]) }
            }
            return groups.compactMap { group in
                guard let first = group.first, let last = group.last, group.count > 2 else { return nil }
                return CGFloat(first + last) / 2
            }
        }
        let bars = centres(green, from: Int(130 * scale), to: Int(165 * scale))
        let dates = centres(gray, from: Int(195 * scale), to: Int(215 * scale))
        #expect(bars.count == 2 && dates.count == 2, "bars \(bars), labels \(dates)")
        for (bar, date) in zip(bars, dates) { #expect(abs(bar - date) <= 6 * scale) }
        #expect(nativeHostedControlPixels(bitmap).selected > 5)
        #expect(nativeHostedContent(bitmap).inkFraction > 0)
    }

    @Test func percentileChartKeepsGoldTopBandsAndBlueWiderBands() throws {
        let buckets = [PlayerPercentileBucket(topPercent: 1, count: 3), .init(topPercent: 10, count: 5), .init(topPercent: 50, count: 2)]
        let chart = AKProfilePercentileChart(buckets: buckets, instrument: .lead, textScale: 1.75)
        let window = nativeHostedWindow(chart, size: CGSize(width: 420, height: 160))
        defer { window.close() }
        chart.layoutSubtreeIfNeeded()
        let bitmap = try nativeHostedImage(chart)
        #expect(nativeHostedStatusPixels(bitmap).gold > 10)
        #expect(nativeHostedControlPixels(bitmap).selected > 20)
        #expect(chart.accessibilityIdentifier() == "fst.player.percentile-chart.Solo_Guitar")
        #expect(!chart.isAccessibilityElement())
    }

    @Test func placeholderRedactsAndSpeaksLoadingWithoutLosingTheTile() throws {
        let tile = StatTile(id: "loading", label: "Global Rank", value: "#0,000", isPlaceholder: true)
        let grid = AKProfileUI.tiles([tile], prefix: "fst.test.closure", scope: "overview", scale: 1.75) { _ in }
        let window = nativeHostedWindow(grid, size: CGSize(width: 420, height: 160))
        defer { window.close() }
        let holder = try #require(qzNativeControl("fst.test.closure.overview.loading", in: grid))
        let field = try #require(holder.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSTextField }.first { $0.stringValue == "#0,000" })
        #expect(holder.accessibilityValue() as? String == "Loading")
        #expect(holder.accessibilityLabel() == "Global Rank")
        #expect(field.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .clear)
        #expect(!field.isAccessibilityElement())
    }

    @Test func bandDetailReflectsLiveIsolatedRanksAndRestoresTheSavedMetric() async throws {
        let suite = "fst.tests.ak-profile-closure.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = PagePreferenceStore(defaults: defaults)
        preferences.set(PagePreferences.bandDetailRankBy, .weighted)
        let band = akProfileClosureBand(akProfileClosureContext(try await akJourneySession()), settings: defaults)
        let window = akJourneyWindow(band, size: CGSize(width: 900, height: 1200))
        defer { window.close() }
        let off = ["total-score-rank", "best-song-rank", "avg-rank"]
        let on = ["adjusted-rank", "weighted-rank", "fc-rate-rank"] + off
        try await akJourneyAwait { akProfileClosureNode(band.view, "fst.band.stat.statistics.total-score-rank") != nil }
        #expect(band.pageMenus.experimentalRanks == false)
        #expect(band.pageMenus.rankBy?.selected == BandRankingMetric.totalscore.rawValue)
        #expect(band.toolbarActions.allSatisfy { $0.identifier.rawValue != "fst.band-rankings.rank-by-menu" })
        #expect(akProfileClosureRankTiles(band) == off)
        defaults.set(true, forKey: ExperimentalRanks.storageKey)
        try await akJourneyAwait { akProfileClosureNode(band.view, "fst.band.stat.statistics.adjusted-rank") != nil }
        #expect(band.pageMenus.rankBy?.selected == BandRankingMetric.weighted.rawValue)
        #expect(band.toolbarActions.contains { $0.identifier.rawValue == "fst.band-rankings.rank-by-menu" })
        #expect(akProfileClosureRankTiles(band) == on)
        let options = try #require(band.pageMenus.rankBy?.options)
        #expect(options.map(\.id) == ["totalscore", "adjusted", "weighted", "fcrate"])
        defaults.set(false, forKey: ExperimentalRanks.storageKey)
        try await akJourneyAwait { akProfileClosureNode(band.view, "fst.band.stat.statistics.adjusted-rank") == nil }
        #expect(band.pageMenus.rankBy?.selected == BandRankingMetric.totalscore.rawValue)
        #expect(band.toolbarActions.allSatisfy { $0.identifier.rawValue != "fst.band-rankings.rank-by-menu" })
        #expect(akProfileClosureRankTiles(band) == off)
        #expect(preferences.value(PagePreferences.bandDetailRankBy) == .weighted)
        defaults.set(true, forKey: ExperimentalRanks.storageKey)
        try await akJourneyAwait { akProfileClosureNode(band.view, "fst.band.stat.statistics.weighted-rank") != nil }
        #expect(band.pageMenus.rankBy?.selected == BandRankingMetric.weighted.rawValue)
        #expect(akProfileClosureRankTiles(band) == on)
    }

    @Test func bandDetailNamesActionsAndUnknownSongWithoutExposingRawID() async throws {
        let navigator = AKStateNavigator()
        let band = akProfileClosureBand(akProfileClosureContext(try await akJourneySession(), navigator: navigator))
        let window = akJourneyWindow(band, size: CGSize(width: 900, height: 1400))
        defer { window.close() }
        try await akJourneyAwait {
            akProfileClosureNode(band.view, "fst.band.song-row.fixture-pulse")?.role == "AXButton"
                && akProfileClosureNode(band.view, "fst.band.song-row.fixture-ghost-song") != nil
        }
        let member = try #require(qzNativeControl("fst.band.member.fixture-band-1-a", in: band.view) as? NSButton)
        #expect(member.accessibilityLabel()?.hasPrefix("View Band 1 Member A") == true)
        #expect(member.accessibilityPerformPress())
        #expect(navigator.pushed.last == .player(accountId: "fixture-band-1-a", displayName: "Band 1 Member A"))
        let song = try #require(akProfileClosureNode(band.view, "fst.band.song-row.fixture-pulse"))
        #expect(song.name == "Fixture Pulse, Top 10%, rank 1 of 10")
        #expect(song.value.contains("rank 1 of 10"))
        let unknown = try #require(akProfileClosureNode(band.view, "fst.band.song-row.fixture-ghost-song"))
        #expect(unknown.name.contains("Unknown Song") && !unknown.name.contains("fixture-ghost-song"))
        #expect(unknown.role == "AXStaticText")
        let button = try #require(qzNativeControl(song.id, in: band.view) as? NSButton)
        #expect(button.accessibilityPerformPress())
        guard case let .songDetail(opened) = navigator.pushed.last else { Issue.record("Song did not open"); return }
        #expect(opened.songId == "fixture-pulse")
    }

    @Test func warmedBandRetainsRowsWhileRefreshIsHeld() async throws {
        let transport = AKProfileClosureTransport()
        let origin = try await RivalsMockService.shared.baseURL()
        let client = try FestivalAPI(baseURL: origin, transport: transport)
        let session = FestivalSession(factory: { client })
        let band = akProfileClosureBand(akProfileClosureContext(session))
        let window = akJourneyWindow(band, size: CGSize(width: 900, height: 1400))
        defer { window.close() }
        let history = "/api/rankings/bands/Band_Duets/fixture-team-1/history"
        let songs = "/api/rankings/bands/Band_Duets/fixture-team-1/songs"
        let ids = ["fst.band.summary-section.heading", "fst.band.history-section.heading", "fst.band.best-songs.heading",
                   "fst.band.song-row.fixture-pulse", "fst.band.worst-songs.heading", "fst.band.song-row.fixture-ghost-song"]
        try await akJourneyAwait {
            akProfileClosureNode(band.view, "fst.band.song-row.fixture-pulse")?.role == "AXButton"
                && akProfileClosureNode(band.view, "fst.band.song-row.fixture-ghost-song") != nil
                && akProfileClosureNode(band.view, "fst.band.rank-history.2024-01-03") != nil
        }
        let latest = try #require(akProfileClosureNode(band.view, "fst.band.rank-history.latest"))
        let point = try #require(akProfileClosureNode(band.view, "fst.band.rank-history.2024-01-03"))
        let pulse = try #require(akProfileClosureNode(band.view, "fst.band.song-row.fixture-pulse"))
        #expect(latest.name.hasPrefix("Latest ") && latest.name.contains("rank 3") && point.value.contains("Rank 3"),
                "\(latest.name), \(point.value)")
        #expect(pulse.name == "Fixture Pulse, Top 10%, rank 1 of 10")
        let publication = try #require(await transport.publication(history))
        #expect(await transport.publication(songs) == publication)
        await transport.holdReads()
        defer { Task { await transport.releaseReads() } }
        let previousHistory = await transport.count(history)
        let previousSongs = await transport.count(songs)
        let refresh = Task { @MainActor in await band.refresh() }
        var budget = NativeHostedPollBudget(.seconds(12))
        while !budget.isExhausted {
            if await transport.count(history) > previousHistory, await transport.count(songs) > previousSongs { break }
            try await budget.sleep(for: .milliseconds(40))
        }
        #expect(await transport.count(history) > previousHistory)
        #expect(await transport.count(songs) > previousSongs)
        func retained() throws {
            let nodes = akJourneyAX(band.view)
            let positions = try ids.map { id in try #require(nodes.firstIndex { $0.id == id }) }
            #expect(positions == positions.sorted())
            #expect(akProfileClosureNode(band.view, latest.id)?.name == latest.name)
            #expect(akProfileClosureNode(band.view, point.id)?.value == point.value)
            #expect(akProfileClosureNode(band.view, pulse.id)?.name == pulse.name)
            #expect(akProfileClosureNode(band.view, "fst.band.song-row.fixture-ghost-song")?.name.contains("Unknown Song") == true)
            #expect(nodes.filter { $0.id == "fst.band.history.error" || $0.id == "fst.band.best-songs.error"
                || $0.id == "fst.band.worst-songs.error" || $0.id == "fst.service-status.inline" }.isEmpty)
            #expect(!nodes.contains { $0.name.contains("Scores are updating") })
            #expect(akProfileClosureNode(band.view, "fst.band.best-songs.loading") == nil)
            #expect(akProfileClosureNode(band.view, "fst.band.rank-history.loading") == nil)
            #expect(akProfileClosureNode(band.view, "fst.band.best-songs-empty") == nil)
            #expect(akProfileClosureNode(band.view, "fst.band.worst-songs-empty") == nil)
        }
        try retained()
        await transport.releaseReads()
        await transport.awaitFreeze()
        await refresh.value
        await Task.yield()
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(await transport.frozenPublication(history) == publication)
        #expect(await transport.frozenPublication(songs) == publication)
        try retained()
    }

    @Test func emptyBandsAndTableRowsRemainNamedAtLargerText() async throws {
        let session = try await akJourneySession()
        let profile = AKPlayerProfileController(context: akProfileClosureContext(session), accountId: "fixture-player-2",
                                                displayName: nil, textScale: 1.75)
        let window = akJourneyWindow(profile, size: CGSize(width: 420, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akProfileClosureNode(profile.view, "fst.player.bands.empty.quads") != nil }
        let nodes = akJourneyAX(profile.view, includeSubviews: false).filter { $0.isElement && !$0.name.isEmpty }
        let link = try #require(nodes.firstIndex { $0.id == "fst.player.bands-link" })
        let expected = ["duos", "trios", "quads"].flatMap {
            ["fst.player.bands.group.\($0).heading", "fst.player.bands.empty.\($0)"]
        }
        let positions = try expected.map { id in try #require(nodes.firstIndex { $0.id == id }) }
        #expect(positions == positions.sorted() && positions.allSatisfy { $0 > link })
        #expect(nodes.filter { $0.name == "No Bands Yet" || $0.name.contains("Band lineups will appear here") }.count == 3)
        for group in ["duos", "trios", "quads"] {
            let empty = try #require(qzNativeControl("fst.player.bands.empty.\(group)", in: profile.view))
            #expect(empty.isAccessibilityElement() && empty.accessibilityRole() == .staticText)
            #expect(empty.accessibilityLabel() == "No Bands Yet, Band lineups will appear here once this player posts band scores.")
            #expect(empty.frame.height >= 44)
            #expect(akProfileClosureText(empty).contains("No Bands Yet"))
            #expect(nodes.filter { $0.id == "fst.player.bands.empty.\(group)" }.count == 1)
        }
        let navigator = AKStateNavigator()
        let bands = AKPlayerBandsController(context: akProfileClosureContext(session, navigator: navigator),
                                            accountId: "fixture-player-1", displayName: nil, group: .all, textScale: 1.75)
        let bandsWindow = akJourneyWindow(bands, size: CGSize(width: 420, height: 700))
        defer { bandsWindow.close() }
        try await akJourneyAwait {
            bands.selectionCount > 0 && akJourneyAX(bands.view).contains {
                $0.id.hasPrefix("fst.player-bands.row.") && $0.role == "AXButton" && $0.enabled
            }
        }
        let table = try #require(bands.view.subviews.compactMap { $0 as? NSScrollView }.first?.documentView as? NSTableView)
        let row = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let payload = try await session.playerBands(accountId: "fixture-player-1", group: .all, page: 1, pageSize: 25)
        let entry = try #require(payload.list.entries.first)
        #expect(entry.id == "fixture-band-1" && entry.bandType == "Band_Duets" && entry.teamKey == "fixture-team-1")
        #expect(row.accessibilityRole() == .button && row.isAccessibilityEnabled())
        #expect(row.accessibilityIdentifier() == "fst.player-bands.row.\(entry.id)")
        #expect(row.accessibilityLabel() == entry.membersLabel)
        #expect(row.accessibilityValue() as? String == "\(entry.appearanceCount.formatted()) songs together")
        #expect(row.accessibilityHelp() == "Opens band")
        #expect(row.frame.height >= 44)
        #expect(row.accessibilityPerformPress())
        #expect(navigator.pushed == [.band(bandId: entry.bandId, name: entry.membersLabel, bandType: entry.bandType, teamKey: entry.teamKey)])
        #expect(bands.selectionCount > 0 && table.rowHeight >= 48)
    }

    @Test(arguments: [CGFloat(420), 900])
    func populatedBandGroupsKeepOneHeadingAndReadingOrderAtLargerText(width: CGFloat) async throws {
        let profile = AKPlayerProfileController(context: akProfileClosureContext(try await akJourneySession()),
                                                accountId: "fixture-player-1", displayName: nil, textScale: 1.75)
        let window = akJourneyWindow(profile, size: CGSize(width: width, height: 900))
        defer { window.close() }
        try await akJourneyAwait { akProfileClosureNode(profile.view, "fst.player.bands.group.quads") != nil }
        let nodes = akJourneyAX(profile.view)
        let headings = try ["duos", "trios", "quads"].map { key in
            try #require(nodes.firstIndex { $0.id == "fst.player.bands.group.\(key).heading" })
        }
        #expect(headings == headings.sorted())
        for group in ["duos", "trios", "quads"] {
            let id = "fst.player.bands.group.\(group).heading"
            #expect(nodes.filter { $0.id == id }.count == 1)
        }
        for (group, count) in [("duos", 6), ("trios", 6), ("quads", 4)] {
            let groupView = try #require(qzNativeControl("fst.player.bands.group.\(group)", in: profile.view))
            let card = try #require(qzNativeControl("fst.player.bands.card.\(group)", in: groupView) as? AKCardView)
            let groupNodes = akJourneyAX(groupView).filter { $0.isElement && !$0.name.isEmpty }
            let groupRows = groupNodes.filter { $0.id.hasPrefix("fst.player.bands.row.") }
            #expect(groupRows.count == count)
            #expect(groupNodes.first?.id == "fst.player.bands.group.\(group).heading")
            #expect(groupRows.map(\.id) == Array(groupNodes.dropFirst().prefix(count)).map(\.id))
            var bottom: CGFloat = 0
            for node in groupRows {
                let row = try #require(qzNativeControl(node.id, in: card) as? NSButton)
                let fields = akProfileClosureFields(row)
                #expect(fields.map(\.stringValue).filter { $0 != node.value }.joined(separator: " + ") == node.name)
                #expect(fields.contains { $0.stringValue == node.value })
                #expect(fields.allSatisfy { !$0.isAccessibilityElement() && $0.cell?.isAccessibilityElement() != true })
                #expect(akJourneyAX(row).filter { $0.isElement && !$0.name.isEmpty }.map(\.id) == [node.id])
                let frame = row.convert(row.bounds, to: card)
                #expect(card.bounds.insetBy(dx: -1, dy: -1).contains(frame))
                #expect(abs(frame.minY - bottom) <= 1 && abs(frame.width - card.bounds.width) <= 1)
                #expect(frame.height >= 48)
                bottom = frame.maxY
            }
            if group == "quads" {
                #expect(groupNodes.last?.id == groupRows.last?.id)
                #expect(qzNativeControl("fst.player.bands.view-all.quads", in: groupView) == nil)
                #expect(abs(bottom - card.bounds.height) <= 1)
            } else {
                let actionID = "fst.player.bands.view-all.\(group)"
                let action = try #require(qzNativeControl(actionID, in: card) as? AKViewAllButton)
                let font = try #require(action.attributedTitle.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
                #expect(abs(font.pointSize - NSFont.preferredFont(forTextStyle: .body).pointSize * 1.75) < 0.1)
                #expect(groupNodes.last?.id == actionID)
                #expect(groupNodes.last?.role == "AXButton")
                #expect(groupNodes.last?.name == (group == "duos" ? "View All Bands (18), Duos" : "View All Bands (8), Trios"))
                let frame = action.convert(action.bounds, to: card)
                let inset = FestivalGroupCardMetrics.actionInset
                #expect(card.bounds.insetBy(dx: -1, dy: -1).contains(frame))
                #expect(frame.minY >= bottom - 1 && frame.height >= 48)
                #expect(abs(frame.width + 2 * inset - card.bounds.width) <= 1)
                #expect(abs(frame.maxY + inset - card.bounds.maxY) <= 1)
            }
        }
        let rows = nodes.filter { $0.id.hasPrefix("fst.player.bands.row.") }
        #expect(rows.count == 16 && rows.allSatisfy { $0.role == "AXButton" && $0.enabled })
        #expect(rows.allSatisfy { !$0.name.contains("Duos") && !$0.name.contains("Trios") && !$0.name.contains("Quads") })
        let first = try #require(qzNativeControl("fst.player.bands.group.duos.heading", in: profile.view) as? NSTextField)
        #expect(first.font?.pointSize ?? 0 > NSFont.preferredFont(forTextStyle: .title2).pointSize)
    }
}
#endif
