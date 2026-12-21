#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

@MainActor
private func akProfileParityPage(size: CGSize) async throws -> (NSViewController, NSWindow) {
    let origin = try await RivalsMockService.shared.baseURL()
    let session = try akJourneySession(origin: origin, account: ("fixture-player-1", "Fixture Player 1"))
    let model = MacAppModel(session: session, storage: nil)
    let context = AKContext(model: model, navigator: nil, section: .songs)
    let page = AKRouteDestination.make(.player(accountId: "fixture-player-2", displayName: "Fixture Player 2"), context: context)
    let window = akJourneyWindow(page, size: size)
    do {
        try await akJourneyAwait {
            ["Solo_Guitar", "Solo_Drums"].allSatisfy { instrument in
                let id = "fst.player.rank-history.\(instrument)"
                return qzNativeControl("\(id).range", in: page.view) != nil
                    && akJourneyReachableAX(page.view).contains { $0.id == "\(id).2026-09-27" }
            }
        }
    } catch {
        window.close()
        throw error
    }
    page.view.layoutSubtreeIfNeeded()
    return (page, window)
}

/// A mounted, wide profile must leave enough native text-field width for both dates.
@MainActor
@Test(.serialized, arguments: [CGSize(width: 951, height: 669), CGSize(width: 1280, height: 800)])
func akProfileHistoryRangeFitsOnMountedPage(size: CGSize) async throws {
    let (page, window) = try await akProfileParityPage(size: size)
    defer { window.close() }
    for instrument in ["Solo_Guitar", "Solo_Drums"] {
        let id = "fst.player.rank-history.\(instrument)"
        let chart = try #require(qzNativeControl(id, in: page.view) as? AKProfileHistory)
        let range = try #require(qzNativeControl("\(id).range", in: page.view) as? NSTextField)
        #expect(range.stringValue.contains(RankHistoryChartFormat.axisDate("2026-09-21")))
        #expect(range.stringValue.contains(RankHistoryChartFormat.axisDate("2026-09-27")))
        #expect(chart.bounds.width > range.fittingSize.width + 16)
        #expect(range.bounds.width >= range.fittingSize.width, "\(instrument): \(range.bounds.width) < \(range.fittingSize.width)")
        _ = try akJourneyBitmap(window, name: "profile-\(instrument)-\(Int(size.width))", reachableOnly: true, content: chart)
    }
}

/// The page's reachable native navigation order must retain chronological chart points.
@MainActor
@Test(.serialized, arguments: [CGSize(width: 951, height: 669), CGSize(width: 1280, height: 800)])
func akProfileHistoryPointsReadChronologicallyOnMountedPage(size: CGSize) async throws {
    let (page, window) = try await akProfileParityPage(size: size)
    defer { window.close() }
    let nodes = akJourneyReachableAX(page.view)
    for instrument in ["Solo_Guitar", "Solo_Drums"] {
        let prefix = "fst.player.rank-history.\(instrument).2026-09-"
        let actual = nodes.filter { $0.id.hasPrefix(prefix) }.map(\.id)
        let expected = (21...27).map { "\(prefix)\($0)" }
        #expect(actual == expected, "\(instrument): \(actual)")
    }
}

/// Chart content must flow directly into its statistics in the reachable page tree.
@MainActor
@Test(.serialized, arguments: [CGSize(width: 951, height: 669), CGSize(width: 1280, height: 800)])
func akProfileHistoryFlowsIntoStatisticsOnMountedPage(size: CGSize) async throws {
    let (page, window) = try await akProfileParityPage(size: size)
    defer { window.close() }
    let nodes = akJourneyReachableAX(page.view)
    for instrument in ["Solo_Guitar", "Solo_Drums"] {
        let id = "fst.player.rank-history.\(instrument)"
        let lastPoint = try #require(nodes.firstIndex { $0.id == "\(id).2026-09-27" })
        let range = try #require(nodes.firstIndex { $0.id == "\(id).range" })
        let statistic = try #require(nodes.firstIndex { $0.id == "fst.player.stat.\(instrument).songs-played" })
        #expect(range == lastPoint + 1)
        #expect(statistic == range + 1, "\(instrument): \(nodes[range...max(range, statistic)])")
    }
}

/// A paged narrow chart keeps both dates readable without colliding with its controls.
@MainActor
@Test(.serialized, arguments: [CGFloat(1), CGFloat(1.5)])
func akProfileHistoryNarrowPagedRangeFits(scale: CGFloat) throws {
    let points = (1...28).map {
        AKProfileHistory.Point(date: String(format: "2026-02-%02d", $0), rank: $0, value: Double($0 * 1_000), total: 100)
    }
    let chart = AKProfileHistory(points: points, identifier: "fst.test.narrow-history", textScale: scale)
    let window = nativeHostedWindow(chart, size: CGSize(width: 270, height: 300))
    defer { window.close() }
    chart.layoutSubtreeIfNeeded()
    let range = try #require(qzNativeControl("fst.test.narrow-history.range", in: chart) as? NSTextField)
    let buttons = chart.subviews.compactMap { $0 as? AKProfileButton }.filter { !$0.isHidden }
    #expect(buttons.count == 4)
    #expect(range.stringValue.contains(RankHistoryChartFormat.axisDate("2026-02-27")))
    #expect(range.stringValue.contains(RankHistoryChartFormat.axisDate("2026-02-28")))
    #expect(chart.bounds.contains(range.frame))
    #expect(range.bounds.width >= range.fittingSize.width)
    #expect(range.bounds.height >= range.fittingSize.height)
    #expect(buttons.allSatisfy { !range.frame.intersects($0.frame) })
    let nodes = akJourneyReachableAX(chart)
    let lastPoint = try #require(nodes.firstIndex { $0.id == "fst.test.narrow-history.2026-02-28" })
    #expect(nodes[lastPoint...].map(\.id) == [
        "fst.test.narrow-history.2026-02-28",
        "fst.test.narrow-history.older",
        "fst.test.narrow-history.back-entry",
        "fst.test.narrow-history.range",
        "fst.test.narrow-history.forward-entry",
        "fst.test.narrow-history.newer"
    ])
    _ = try akJourneyBitmap(window, name: "profile-narrow-\(scale)", reachableOnly: true, content: chart)
}
#endif
