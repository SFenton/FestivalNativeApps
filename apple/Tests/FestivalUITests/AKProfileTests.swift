#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Native Profile tests

@MainActor
private func akProfileContext(_ session: FestivalSession) -> AKContext {
    AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: .statistics)
}

@MainActor
private func akProfileNode(_ root: NSView, _ id: String) -> AKJourneyAXNode? {
    root.layoutSubtreeIfNeeded()
    return akJourneyAX(root).first { $0.id == id }
}

@MainActor
private func akHistoryButton(_ chart: AKProfileHistory, _ id: String) throws -> AKProfileButton {
    try #require(chart.subviews.compactMap { $0 as? AKProfileButton }.first { $0.accessibilityIdentifier() == "fst.test.history.\(id)" })
}

@MainActor
private func akHistoryDates(_ chart: AKProfileHistory) -> [String] {
    akJourneyAX(chart, includeSubviews: false).filter { $0.id.contains("2026-") }.map(\.id)
}

/// The fixture's operationally unpinned service: no response publication for a player.
private struct AKProfileHeaderlessTransport: HTTPTransport {
    let base = URLSessionHTTPTransport()

    func send(_ request: URLRequest) async throws -> HTTPResult {
        let result = try await base.send(request)
        if request.url?.path == "/api/publication" {
            var object = try #require(try JSONSerialization.jsonObject(with: result.data) as? [String: Any])
            object["readyForPinning"] = false
            object["pinningEnabled"] = false
            return HTTPResult(status: result.status, data: try JSONSerialization.data(withJSONObject: object))
        }
        let prefix = "/api/player/"
        guard let path = request.url?.path, path.hasPrefix(prefix),
              !path.dropFirst(prefix.count).contains("/") else { return result }
        var headers: [String: String] = [:]
        if let type = result.header("Content-Type") { headers["Content-Type"] = type }
        return HTTPResult(status: result.status, data: result.data, headers: headers)
    }
}

@MainActor
@Test func akProfileRoutesKeepViewedStatisticsAndBandKeys() async throws {
    let context = akProfileContext(try await akJourneySession())
    let player = try #require(AKProfileRoutes.make(.player(accountId: "fixture-player-1", displayName: "Fixture Player 1"), context: context) as? AKPlayerProfileController)
    #expect(player.title == "Fixture Player 1")
    #expect(player.firstRunPage == nil)
    let statistics = try #require(AKProfileRoutes.root(for: .statistics, context: context) as? AKPlayerProfileController)
    #expect(statistics.firstRunPage == .statistics)
    #expect(AKProfileRoutes.root(for: .songs, context: context) == nil)
    #expect(AKProfileRoutes.make(.leaderboards, context: context) == nil)
    let band = try #require(AKProfileRoutes.make(.band(bandId: "fixture-band", name: "Fixture Band", bandType: "Band_Duets", teamKey: "fixture-team"), context: context) as? AKBandDetailController)
    #expect(band.title == "Fixture Band")
    #expect(AKProfileRoutes.make(.bands, context: context) is AKBandsController)
    #expect(AKProfileRoutes.make(.playerBands(accountId: "fixture-player-1", displayName: "Fixture Player 1"), context: context) is AKPlayerBandsController)
}

@MainActor
@Test func akProfileStatisticsAnonymousHasNamedNativeChooseAction() async throws {
    let context = akProfileContext(try await akJourneySession())
    let controller = try #require(AKProfileRoutes.root(for: .statistics, context: context))
    let window = akJourneyWindow(controller, size: CGSize(width: 900, height: 650))
    defer { window.close() }
    try await akJourneyAwait { akProfileNode(controller.view, "fst.statistics.choose-profile") != nil }
    let choose = try #require(akProfileNode(controller.view, "fst.statistics.choose-profile"))
    #expect(choose.name == "Choose Profile")
    #expect(choose.role == "AXButton")
    #expect(choose.enabled)
    #expect(akJourneyNamedControls(akJourneyAX(controller.view)).isEmpty)
}

@MainActor
@Test func akProfileReadStatesAreNativeAndRetryIsReachable() async throws {
    let context = akProfileContext(try await akJourneySession())
    let syncing = try #require(AKProfileRoutes.make(.player(accountId: "fixture-syncing", displayName: "Syncing"), context: context) as? AKPlayerProfileController)
    let syncWindow = akJourneyWindow(syncing, size: CGSize(width: 900, height: 650))
    defer { syncWindow.close() }
    try await akJourneyAwait { akProfileNode(syncing.view, "fst.player.syncing") != nil }
    #expect(akJourneyAX(syncing.view).contains { $0.role == "AXButton" && $0.name == "Retry" })
    #expect(syncing.toolbarActions.allSatisfy { $0.identifier.rawValue != "fst.player.identity" })
    #expect(syncing.pageMenus.profile == nil)
    let denied = try #require(AKProfileRoutes.make(.player(accountId: "fixture-denied", displayName: "Denied"), context: context) as? AKPlayerProfileController)
    let deniedWindow = akJourneyWindow(denied, size: CGSize(width: 900, height: 650))
    defer { deniedWindow.close() }
    try await akJourneyAwait { akProfileNode(denied.view, "fst.player.error") != nil }
    #expect(akJourneyAX(denied.view).contains { $0.role == "AXButton" && $0.name == "Retry" })
    #expect(denied.toolbarActions.allSatisfy { $0.identifier.rawValue != "fst.player.identity" })
    #expect(denied.pageMenus.profile == nil)
}

@MainActor
@Test func akProfileHistoryPagesAdvertiseTheAvailableDirection() throws {
    let points = (1...28).map {
        AKProfileHistory.Point(date: String(format: "2026-02-%02d", $0), rank: $0, value: Double($0), total: 100)
    }
    let chart = AKProfileHistory(points: points, identifier: "fst.test.history")
    let window = nativeHostedWindow(chart, size: CGSize(width: 340, height: 200))
    defer { window.close() }
    let buttons = chart.subviews.compactMap { $0 as? NSButton }
    let older = try #require(buttons.first { $0.title == "Older" })
    let newer = try #require(buttons.first { $0.title == "Newer" })
    #expect(older.isAccessibilityEnabled() && !newer.isAccessibilityEnabled())
    #expect(akJourneyAX(chart).contains { $0.id == "fst.test.history.2026-02-28" })
    older.performClick(nil)
    #expect(newer.isAccessibilityEnabled())
    #expect(!akJourneyAX(chart).contains { $0.id == "fst.test.history.2026-02-28" })
    newer.performClick(nil)
    #expect(!newer.isAccessibilityEnabled())
}

@MainActor
@Test func akProfileHistoryAxesReadVisibleDatesAndScaleBeforeChronologicalPoints() throws {
    let points = [
        AKProfileHistory.Point(date: "2026-02-03", rank: 3, value: 1_000, total: 100),
        AKProfileHistory.Point(date: "2026-02-05", rank: 8, value: 2_000, total: 100),
        AKProfileHistory.Point(date: "2026-02-07", rank: 15, value: 3_000, total: 100),
    ]
    let chart = AKProfileHistory(points: points, identifier: "fst.test.history")
    let window = nativeHostedWindow(chart, size: CGSize(width: 340, height: 200))
    defer { window.close() }
    let prefix = "fst.test.history"
    let nodes = akJourneyAX(chart, includeSubviews: false)
    #expect(nodes.filter { $0.isElement }.map(\.id) == [
        "\(prefix).latest", "\(prefix).axis.leading", "\(prefix).axis.trailing", "\(prefix).axis.bottom",
        "\(prefix).legend",
        "\(prefix).2026-02-03", "\(prefix).2026-02-05", "\(prefix).2026-02-07",
        "\(prefix).range",
    ])
    #expect(nodes.filter { $0.id.contains(".axis.") }.map(\.name) == [
        "Total Score scale, 0 to 3.3K", "Rank scale, #1 to #17", "Dates, 2/3/26 to 2/7/26",
    ])
    #expect(nodes.filter { $0.id.contains(".axis.") }.allSatisfy { $0.role == "AXStaticText" && $0.isElement })
    #expect(nodes.first { $0.id == "\(prefix).legend" }?.name == "Legend: bars show Total Score, the line shows Rank")
    #expect(nodes.first { $0.id == "\(prefix).range" }?.name == "Showing 2/3/26 – 2/7/26")
    #expect(nodes.filter { $0.id.contains("2026-") }.map(\.name) == ["2/3/26", "2/5/26", "2/7/26"])
    #expect(nodes.filter { $0.id.contains("2026-") }.map(\.value) == [
        "Rank 3 of 100, total score 1,000", "Rank 8 of 100, total score 2,000", "Rank 15 of 100, total score 3,000",
    ])
    #expect(nodes.filter { $0.id.contains("2026-") }.allSatisfy { $0.role == "AXStaticText" && $0.isElement })
    let children = try #require(chart.accessibilityChildrenInNavigationOrder())
    #expect(children.compactMap { $0.accessibilityIdentifier?() }.filter { $0.contains(".axis.") || $0.contains("2026-") || $0.hasSuffix(".legend") } == [
        "\(prefix).axis.leading", "\(prefix).axis.trailing", "\(prefix).axis.bottom",
        "\(prefix).legend",
        "\(prefix).2026-02-03", "\(prefix).2026-02-05", "\(prefix).2026-02-07",
    ])
    let axis = try #require(children.first { $0.accessibilityIdentifier?() == "\(prefix).axis.leading" })
    #expect(axis.accessibilityFrame().width > 0 && axis.accessibilityFrame().height > 0)
}

@MainActor
@Test func akProfileHistoryDateAxisFollowsTheVisiblePageAndOnePoint() throws {
    let points = (1...28).map {
        AKProfileHistory.Point(date: String(format: "2026-02-%02d", $0), rank: $0, value: Double($0), total: 100)
    }
    let chart = AKProfileHistory(points: points, identifier: "fst.test.history")
    let window = nativeHostedWindow(chart, size: CGSize(width: 340, height: 200))
    defer { window.close() }
    let dateID = "fst.test.history.axis.bottom"
    #expect(akJourneyAX(chart).first { $0.id == dateID }?.name == "Dates, 2/26/26 to 2/28/26")
    #expect(akJourneyAX(chart).first { $0.id == "fst.test.history.axis.leading" }?.name == "Total Score scale, 0 to 31")
    #expect(akJourneyAX(chart).first { $0.id == "fst.test.history.axis.trailing" }?.name == "Rank scale, #25 to #29")
    let buttons = chart.subviews.compactMap { $0 as? NSButton }
    let older = try #require(buttons.first { $0.title == "Older" })
    let newer = try #require(buttons.first { $0.title == "Newer" })
    older.performClick(nil)
    #expect(akJourneyAX(chart).first { $0.id == dateID }?.name == "Dates, 2/23/26 to 2/25/26")
    #expect(akJourneyAX(chart).first { $0.id == "fst.test.history.axis.leading" }?.name == "Total Score scale, 0 to 28")
    #expect(akJourneyAX(chart).first { $0.id == "fst.test.history.axis.trailing" }?.name == "Rank scale, #22 to #26")
    #expect(akJourneyAX(chart).filter { $0.id.hasPrefix("fst.test.history.2026-") }.map(\.name) == ["2/23/26", "2/24/26", "2/25/26"])
    newer.performClick(nil)
    #expect(akJourneyAX(chart).first { $0.id == dateID }?.name == "Dates, 2/26/26 to 2/28/26")

    let single = AKProfileHistory(points: [points[0]], identifier: "fst.test.single")
    let singleWindow = nativeHostedWindow(single, size: CGSize(width: 340, height: 200))
    defer { singleWindow.close() }
    #expect(akJourneyAX(single).first { $0.id == "fst.test.single.axis.bottom" }?.name == "Dates, 2/1/26")
    #expect(akJourneyAX(single).first { $0.id == "fst.test.single.range" }?.name == "Showing 2/1/26")
}

@MainActor
@Test func akProfileHistoryTrackpadPagesOncePerHorizontalGesture() throws {
    let points = (1...28).map {
        AKProfileHistory.Point(date: String(format: "2026-02-%02d", $0), rank: $0, value: Double($0), total: 100)
    }
    let chart = AKProfileHistory(points: points, identifier: "fst.test.history")
    let window = nativeHostedWindow(chart, size: CGSize(width: 340, height: 220))
    defer { window.close() }
    func wheel(_ x: Int32, _ y: Int32, _ phase: CGScrollPhase) throws {
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                         wheel1: y, wheel2: x, wheel3: 0))
        wheel.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
        let event = try #require(NSEvent(cgEvent: wheel))
        try #require(event.hasPreciseScrollingDeltas && event.scrollingDeltaX == CGFloat(x))
        chart.scrollWheel(with: event)
    }
    try wheel(30, 1, .began)
    #expect(akHistoryDates(chart).last == "fst.test.history.2026-02-28")
    try wheel(30, 1, .changed)
    #expect(akHistoryDates(chart).last == "fst.test.history.2026-02-25")
    try wheel(90, 0, .changed)
    try wheel(0, 0, .ended)
    #expect(akHistoryDates(chart).last == "fst.test.history.2026-02-25")
    try wheel(70, 100, .began)
    try wheel(0, 0, .ended)
    #expect(akHistoryDates(chart).last == "fst.test.history.2026-02-25")
    try wheel(-65, 0, .began)
    try wheel(0, 0, .ended)
    #expect(akHistoryDates(chart).last == "fst.test.history.2026-02-28")
    #expect(try !akHistoryButton(chart, "newer").isAccessibilityEnabled())
}

@MainActor
@Test func akProfileHistoryStepsPagesAndSwipesShareTheRangeAndNativeActions() throws {
    let points = (1...28).map {
        AKProfileHistory.Point(date: String(format: "2026-02-%02d", $0), rank: $0, value: Double($0), total: 100)
    }
    let chart = AKProfileHistory(points: points, identifier: "fst.test.history")
    let window = nativeHostedWindow(chart, size: CGSize(width: 340, height: 220))
    defer { window.close() }
    let older = try akHistoryButton(chart, "older")
    let back = try akHistoryButton(chart, "back-entry")
    let forward = try akHistoryButton(chart, "forward-entry")
    let newer = try akHistoryButton(chart, "newer")
    let controlIDs = ["older", "back-entry", "range", "forward-entry", "newer"]
    #expect(akJourneyAX(chart, includeSubviews: false).filter { $0.isElement }.suffix(5).map(\.id) ==
            controlIDs.map { "fst.test.history.\($0)" })
    #expect(akJourneyAX(chart).first { $0.id == "fst.test.history.range" }?.name == "Showing 2/26/26 – 2/28/26")
    #expect(older.accessibilityLabel() == "Back one page" && newer.accessibilityLabel() == "Forward one page")
    #expect(back.accessibilityLabel() == "Back one entry" && forward.accessibilityLabel() == "Forward one entry")
    #expect(!forward.isEnabled && !newer.isEnabled && back.isEnabled && older.isEnabled)
    #expect(back.accessibilityPerformPress())
    #expect(akHistoryDates(chart) == ["fst.test.history.2026-02-25", "fst.test.history.2026-02-26", "fst.test.history.2026-02-27"])
    #expect(forward.isEnabled && newer.isEnabled)
    #expect(older.accessibilityPerformPress())
    #expect(akHistoryDates(chart).first == "fst.test.history.2026-02-22")
    #expect(!chart.handleChartSwipe(deltaX: 20, deltaY: 0))
    #expect(!chart.handleChartSwipe(deltaX: 80, deltaY: 100))
    #expect(chart.handleChartSwipe(deltaX: -80, deltaY: 10))
    #expect(akHistoryDates(chart).first == "fst.test.history.2026-02-25")
    #expect(chart.handleChartSwipe(deltaX: 80, deltaY: 10))
    #expect(akHistoryDates(chart).first == "fst.test.history.2026-02-22")
    #expect(newer.accessibilityPerformPress())
    #expect(akHistoryDates(chart).last == "fst.test.history.2026-02-27")
    #expect(forward.accessibilityPerformPress())
    #expect(akHistoryDates(chart).last == "fst.test.history.2026-02-28")
    #expect(!newer.accessibilityPerformPress() && !forward.accessibilityPerformPress())
    #expect(!chart.handleChartSwipe(deltaX: -80, deltaY: 0))
    for _ in 0..<15 { if older.isEnabled { older.performClick(nil) } }
    #expect(akHistoryDates(chart).first == "fst.test.history.2026-02-01")
    #expect(!older.isEnabled && !back.isEnabled && forward.isEnabled && newer.isEnabled)
    #expect(!chart.handleChartSwipe(deltaX: 80, deltaY: 0))
    #expect(akJourneyAX(chart).first { $0.id == "fst.test.history.range" }?.name == "Showing 2/1/26 – 2/3/26")
}

@MainActor
@Test(arguments: [CGFloat(1), 1.75])
func akProfileHistoryNumericAxesAndDatesFitNarrowAndLargeText(_ scale: CGFloat) throws {
    let points = (1...28).map {
        AKProfileHistory.Point(date: String(format: "2026-02-%02d", $0), rank: $0, value: Double($0 * 1_000), total: 100)
    }
    let chart = AKProfileHistory(points: points, identifier: "fst.test.history", textScale: scale)
    let window = nativeHostedWindow(chart, size: CGSize(width: 270, height: 300))
    defer { window.close() }
    chart.layoutSubtreeIfNeeded()
    let plot = chart.chartPlotFrame
    #expect(plot.width > 170 && plot.height >= 70)
    #expect(plot.minX > 12 && plot.maxX < chart.bounds.width - 12)
    let axis = akJourneyAX(chart, includeSubviews: false).filter { $0.id.contains(".axis.") }
    #expect(axis.map(\.name) == ["Total Score scale, 0 to 30.8K", "Rank scale, #26 to #29", "Dates, 2/27/26 to 2/28/26"])
    let dates = chart.chartDateLabels
    #expect(!dates.isEmpty && dates.last?.text == "2/28/26")
    #expect(dates.allSatisfy { $0.frame.minX >= 0 && $0.frame.maxX <= chart.bounds.width && $0.frame.minY >= plot.maxY })
    for (first, second) in zip(dates, dates.dropFirst()) { #expect(first.frame.maxX + 4 <= second.frame.minX) }
    let bitmap = try nativeHostedImage(chart)
    let leading = NSRect(x: 0, y: plot.minY + 8, width: plot.minX - 4, height: plot.height - 16)
    let trailing = NSRect(x: plot.maxX + 4, y: plot.minY + 8, width: chart.bounds.width - plot.maxX - 4, height: plot.height - 16)
    #expect(nativeHostedBrightSamples(in: leading, of: bitmap, hostSize: chart.bounds.size, threshold: 100) > 0)
    #expect(nativeHostedBrightSamples(in: trailing, of: bitmap, hostSize: chart.bounds.size, threshold: 100) > 0)
    let controls = chart.subviews.compactMap { $0 as? AKProfileButton }
    #expect(controls.count == 4 && controls.allSatisfy { $0.frame.width >= 28 && $0.frame.height >= 28 && chart.bounds.contains($0.frame) })
    #expect(controls.filter { !$0.isHidden }.count == 4)
    let ordered = [try akHistoryButton(chart, "older"), try akHistoryButton(chart, "back-entry"),
                   try akHistoryButton(chart, "forward-entry"), try akHistoryButton(chart, "newer")]
    for (first, second) in zip(ordered, ordered.dropFirst()) { #expect(first.frame.maxX <= second.frame.minX) }
    let range = try #require(chart.subviews.compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "fst.test.history.range" })
    #expect(range.frame.minY >= plot.maxY && chart.bounds.contains(range.frame))
    if range.frame.maxY > ordered[0].frame.minY {
        #expect(range.frame.minX >= ordered[1].frame.maxX && range.frame.maxX <= ordered[2].frame.minX)
    }
    let legend = try #require(akJourneyAX(chart).first { $0.id == "fst.test.history.legend" })
    #expect(legend.role == "AXStaticText" && legend.name == "Legend: bars show Total Score, the line shows Rank")
    #expect(legend.frame.width > 0 && legend.frame.height > 0)
    let axisFrames = akJourneyAX(chart, includeSubviews: false).filter { $0.id.hasPrefix("fst.test.history.2026-") }.map(\.frame)
    #expect(axisFrames.count == akHistoryDates(chart).count && axisFrames.allSatisfy { $0.width > 0 && $0.height > 0 })
    #expect(axisFrames.allSatisfy { abs($0.width - plot.width / CGFloat(akHistoryDates(chart).count)) < 1 })
}

@MainActor
@Test func akProfileHistoryResizeKeepsAnOlderAnchorAndFollowsLatest() throws {
    let points = (1...28).map {
        AKProfileHistory.Point(date: String(format: "2026-02-%02d", $0), rank: $0, value: Double($0), total: 100)
    }
    let chart = AKProfileHistory(points: points, identifier: "fst.test.history")
    let window = nativeHostedWindow(chart, size: CGSize(width: 340, height: 220))
    defer { window.close() }
    let older = try akHistoryButton(chart, "older")
    let newer = try akHistoryButton(chart, "newer")
    older.performClick(nil)
    #expect(akHistoryDates(chart).first == "fst.test.history.2026-02-23")
    window.setContentSize(NSSize(width: 270, height: 220))
    chart.layoutSubtreeIfNeeded()
    #expect(akHistoryDates(chart).first == "fst.test.history.2026-02-23")
    window.setContentSize(NSSize(width: 340, height: 220))
    chart.layoutSubtreeIfNeeded()
    #expect(akHistoryDates(chart).first == "fst.test.history.2026-02-23")
    newer.performClick(nil)
    #expect(akHistoryDates(chart).last == "fst.test.history.2026-02-28")
    window.setContentSize(NSSize(width: 270, height: 220))
    chart.layoutSubtreeIfNeeded()
    #expect(akHistoryDates(chart) == ["fst.test.history.2026-02-27", "fst.test.history.2026-02-28"])
}

@MainActor
@Test func akProfileHistoryBandMetricNamesLegendAndNumericTicks() throws {
    let points = [
        AKProfileHistory.Point(date: "2026-02-03", rank: 3, value: 0.2, total: 100),
        AKProfileHistory.Point(date: "2026-02-05", rank: 8, value: 0.4, total: 100),
    ]
    let chart = AKProfileHistory(points: points, identifier: "fst.test.history", valueKind: .band(.fcrate))
    let window = nativeHostedWindow(chart, size: CGSize(width: 340, height: 220))
    defer { window.close() }
    let nodes = akJourneyAX(chart, includeSubviews: false)
    #expect(nodes.first { $0.id == "fst.test.history.legend" }?.name == "Legend: bars show FC Rate, the line shows Rank")
    #expect(nodes.first { $0.id == "fst.test.history.axis.leading" }?.name == "FC Rate scale, 0 to 44%")
    #expect(nodes.first { $0.id == "fst.test.history.latest" }?.name.contains("band rank 8") == true)
}

@MainActor
@Test func akProfileLoadedDataAndQuickLinksKeepNativeReadingOrder() async throws {
    let context = akProfileContext(try await akJourneySession())
    let controller = try #require(AKProfileRoutes.make(.player(accountId: "fixture-player-1", displayName: "Fixture Player 1"), context: context) as? AKPlayerProfileController)
    let window = akJourneyWindow(controller, size: CGSize(width: 1100, height: 750))
    defer { window.close() }
    try await akJourneyAwait { akProfileNode(controller.view, "fst.player.instrument.Solo_Guitar") != nil }
    let nodes = akJourneyAX(controller.view)
    let overview = try #require(nodes.firstIndex { $0.id == "fst.player.overview" })
    let instrument = try #require(nodes.firstIndex { $0.id == "fst.player.instrument.Solo_Guitar" })
    #expect(overview < instrument)
    #expect(nodes.contains { $0.id == "fst.player.stat.overview.songs-played" && !$0.value.isEmpty })
    #expect(controller.quickLinks?.sections.contains { $0.id == "global" } == true)
    #expect(controller.quickLinks?.sections.contains { $0.id == "instrument:Solo_Guitar" } == true)
    #expect(controller.quickLinks?.sections.contains { $0.id == "bands" } == true)
    #expect(controller.toolbarActions.contains { $0.identifier.rawValue == "fst.player.identity" && $0.isEnabled })
    #expect(akJourneyNamedControls(nodes).isEmpty)
}

@MainActor
@Test func akProfileStartsAtGlobalHeadingAndReadsEachPlainTileOnce() async throws {
    let context = akProfileContext(try await akJourneySession(player: true))
    let controller = try #require(AKProfileRoutes.make(.player(accountId: "fixture-player-1", displayName: nil), context: context) as? AKPlayerProfileController)
    let window = akJourneyWindow(controller, size: CGSize(width: 900, height: 750))
    defer { window.close() }
    try await akJourneyAwait { akProfileNode(controller.view, "fst.player.instrument.Solo_Guitar") != nil }
    let nodes = akJourneyAX(controller.view)
    let available = try #require(nodes.firstIndex { $0.id == "fst.player.available" })
    let first = try #require(nodes[(available + 1)...].first { !$0.name.isEmpty })
    #expect(first.id == "fst.player.overview.heading" && first.role == "AXHeading" && first.name == "Global Statistics", "\(first)")
    #expect(controller.title == "Fixture Player 1")
    #expect(!nodes.contains { $0.id == "fst.player.name" || $0.id == "fst.player.unverified" || $0.id == "fst.player.preview-changed" })
    #expect(!nodes.contains { $0.name == "Fixture Player 1" })
    let elements = macAccessibilityTree(controller.view).filter(\.isElement)
    #expect(elements.filter { $0.identifier == "fst.player.stat.overview.best-rank" }.count == 1)
    #expect(elements.filter { $0.identifier == "fst.player.stat.overview.gold-stars" }.count == 1)
    #expect(!elements.contains { $0.identifier.isEmpty && ($0.spokenName == "Best Rank" || $0.spokenName == "Gold Stars") })
    #expect(macAccessibilityFindings(macAccessibilityTree(controller.view)) == [])
}

@MainActor
@Test func akProfileUnpinnedReadStartsAtHeadingWithoutLegacyNotice() async throws {
    let origin = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: origin, transport: AKProfileHeaderlessTransport())
    let context = akProfileContext(FestivalSession(factory: { client }))
    let controller = try #require(AKProfileRoutes.make(.player(accountId: "fixture-player-1", displayName: nil), context: context) as? AKPlayerProfileController)
    let window = akJourneyWindow(controller, size: CGSize(width: 900, height: 750))
    defer { window.close() }
    try await akJourneyAwait { akProfileNode(controller.view, "fst.player.instrument.Solo_Guitar") != nil }
    let nodes = akJourneyAX(controller.view)
    let available = try #require(nodes.firstIndex { $0.id == "fst.player.available" })
    let first = try #require(nodes[(available + 1)...].first { !$0.name.isEmpty })
    #expect(first.id == "fst.player.overview.heading" && first.role == "AXHeading", "\(first)")
    #expect(!nodes.contains { $0.id == "fst.player.name" || $0.id == "fst.player.unverified" || $0.id == "fst.player.preview-changed" })
    #expect(!nodes.contains { $0.name == "Fixture Player 1" })
    #expect(macAccessibilityFindings(macAccessibilityTree(controller.view)) == [])
    #expect(controller.pageMenus.profile?.identity == .select && controller.pageMenus.profile?.performIdentity == nil)
    #expect(controller.toolbarActions.contains { $0.identifier.rawValue == "fst.player.identity" && !$0.isEnabled })
}

@MainActor
@Test func akProfileIdentityCommandsMatchTheViewedAccountAndProvenPublication() async throws {
    let anonymous = akProfileContext(try await akJourneySession())
    let select = try #require(AKProfileRoutes.make(.player(accountId: "fixture-player-1", displayName: nil), context: anonymous) as? AKPlayerProfileController)
    let selectWindow = akJourneyWindow(select, size: CGSize(width: 900, height: 650))
    defer { selectWindow.close() }
    #expect(select.toolbarActions.contains { $0.identifier.rawValue == "fst.player.identity" && $0.title == "Select Profile" && !$0.isEnabled })
    try await akJourneyAwait { select.toolbarActions.contains { $0.identifier.rawValue == "fst.player.identity" && $0.isEnabled } }
    #expect(select.pageMenus.profile?.identity == .select && select.pageMenus.profile?.performIdentity != nil)
    let selectIdentity = try #require(select.pageMenus.profile?.performIdentity)
    selectIdentity()
    #expect(anonymous.session.selectedPlayer?.accountId == "fixture-player-1")
    #expect(select.toolbarActions.allSatisfy { $0.identifier.rawValue != "fst.player.identity" })
    #expect(select.pageMenus.profile == nil)

    let selected = akProfileContext(try await akJourneySession(player: true))
    let same = try #require(AKProfileRoutes.make(.player(accountId: "fixture-player-1", displayName: nil), context: selected) as? AKPlayerProfileController)
    let sameWindow = akJourneyWindow(same, size: CGSize(width: 900, height: 650))
    defer { sameWindow.close() }
    try await akJourneyAwait { akProfileNode(same.view, "fst.player.instrument.Solo_Guitar") != nil }
    #expect(same.toolbarActions.allSatisfy { $0.identifier.rawValue != "fst.player.identity" })
    #expect(same.pageMenus.profile == nil)

    let other = try #require(AKProfileRoutes.make(.player(accountId: "fixture-player-2", displayName: nil), context: selected) as? AKPlayerProfileController)
    let otherWindow = akJourneyWindow(other, size: CGSize(width: 900, height: 650))
    defer { otherWindow.close() }
    #expect(other.toolbarActions.contains { $0.identifier.rawValue == "fst.player.identity" && $0.title == "Switch To This Profile" && !$0.isEnabled })
    try await akJourneyAwait { other.toolbarActions.contains { $0.identifier.rawValue == "fst.player.identity" && $0.isEnabled } }
    #expect(other.pageMenus.profile?.identity == .switchTo && other.pageMenus.profile?.performIdentity != nil)
}

@MainActor
@Test func akProfileGlobalRankUnrankedAndFailureStayNative() async throws {
    let context = akProfileContext(try await akJourneySession())
    let unranked = try #require(AKProfileRoutes.make(.player(accountId: "fixture-rank-unranked", displayName: nil), context: context))
    let unrankedWindow = akJourneyWindow(unranked, size: CGSize(width: 900, height: 750))
    defer { unrankedWindow.close() }
    try await akJourneyAwait { akProfileNode(unranked.view, "fst.player.global-rank.Solo_Guitar.unranked") != nil }
    #expect(akProfileNode(unranked.view, "fst.player.stat.Solo_Guitar.global-rank")?.value == "Unranked")

    let failed = try #require(AKProfileRoutes.make(.player(accountId: "fixture-rank-fail", displayName: nil), context: context))
    let failedWindow = akJourneyWindow(failed, size: CGSize(width: 900, height: 750))
    defer { failedWindow.close() }
    try await akJourneyAwait { akProfileNode(failed.view, "fst.player.global-rank.Solo_Guitar.error") != nil }
    #expect(akProfileNode(failed.view, "fst.player.stat.Solo_Guitar.global-rank")?.value == "—")
    #expect(akJourneyAX(failed.view).contains { $0.role == "AXButton" && $0.name == "Retry" })
}

@MainActor
@Test func akProfileBandUnresolvedNeverReadsAndLandingKeepsNamedTargets() async throws {
    let context = akProfileContext(try await akJourneySession())
    let band = try #require(AKProfileRoutes.make(.band(bandId: "fixture-bare", name: nil), context: context))
    let bandWindow = akJourneyWindow(band, size: CGSize(width: 900, height: 650))
    defer { bandWindow.close() }
    #expect(akProfileNode(band.view, "fst.band.unresolved") != nil)
    let landing = try #require(AKProfileRoutes.make(.bands, context: context))
    let landingWindow = akJourneyWindow(landing, size: CGSize(width: 900, height: 650))
    defer { landingWindow.close() }
    let nodes = akJourneyAX(landing.view)
    #expect(nodes.contains { $0.id == "fst.bands.rankings.Band_Duets" && $0.role == "AXButton" && $0.name == "Duos" })
    #expect(nodes.contains { $0.id == "fst.bands.rankings.Band_Trios" && $0.role == "AXButton" && $0.name == "Trios" })
    #expect(nodes.contains { $0.id == "fst.bands.rankings.Band_Quad" && $0.role == "AXButton" && $0.name == "Quads" })
    #expect(akJourneyNamedControls(nodes).isEmpty)
}

@MainActor
@Test func akProfileBandListKeepsPickerAndNativePager() async throws {
    let context = akProfileContext(try await akJourneySession())
    let bands = try #require(AKProfileRoutes.make(.playerBands(accountId: "fixture-player-1", displayName: "Fixture Player 1"), context: context) as? AKPlayerBandsController)
    let window = akJourneyWindow(bands, size: CGSize(width: 900, height: 650))
    defer { window.close() }
    try await akJourneyAwait {
        bands.view.layoutSubtreeIfNeeded()
        return bands.selectionCount > 0 && akProfileNode(bands.view, "fst.player-bands.row.fixture-band-1") != nil
    }
    #expect(akProfileNode(bands.view, "fst.player-bands.group-picker")?.name == "Band Group")
    #expect(akProfileNode(bands.view, "fst.player-bands.row.fixture-band-1") != nil)
    bands.selectedIndex = 0
    #expect(bands.copyText?.isEmpty == false)
    #expect(akJourneyNamedControls(akJourneyAX(bands.view)).isEmpty)
}

@MainActor
@Test func akProfileBandDetailKeepsMembersMetricsHistoryAndSongTargets() async throws {
    let context = akProfileContext(try await akJourneySession())
    let band = try #require(AKProfileRoutes.make(.band(bandId: "fixture-band-1", name: "Fixture Band", bandType: "Band_Duets", teamKey: "fixture-team-1"), context: context) as? AKBandDetailController)
    let window = akJourneyWindow(band, size: CGSize(width: 1100, height: 750))
    defer { window.close() }
    try await akJourneyAwait { akProfileNode(band.view, "fst.band.statistics-section") != nil }
    let nodes = akJourneyAX(band.view)
    let members = try #require(nodes.firstIndex { $0.id == "fst.band.members-section" })
    let summary = try #require(nodes.firstIndex { $0.id == "fst.band.summary-section" })
    let statistics = try #require(nodes.firstIndex { $0.id == "fst.band.statistics-section" })
    #expect(members < summary && summary < statistics)
    #expect(nodes.contains { $0.id == "fst.band.stat.statistics.total-score-rank" })
    #expect(band.quickLinks?.sections.map(\.id) == ["members", "summary", "statistics", "rank-history", "songs"])
    #expect(band.toolbarActions.contains { $0.identifier.rawValue == "fst.profile.quick-links" })
    #expect(akJourneyNamedControls(nodes).isEmpty)
}
#endif
