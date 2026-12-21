#if os(macOS)
import Accessibility
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

/// Serves `/api/publication` and one rank-history body; rejects every other route.
private actor RankHistoryTransport: HTTPTransport {
    let historyJSON: String
    private var paths: [String] = []

    /// - Parameter historyJSON: Body for any `/history` request.
    init(historyJSON: String) { self.historyJSON = historyJSON }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        let path = request.url?.path ?? ""
        paths.append(path)
        guard request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil else {
            throw FestivalAPIError.invalidResource
        }
        if path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        guard path.hasSuffix("/history") else { throw FestivalAPIError.invalidResource }
        return HTTPResult(
            status: 200, data: Data(historyJSON.utf8), headers: ["X-FST-Publication-Id": "7"]
        )
    }

    /// Every route requested, in order.
    func recordedPaths() -> [String] { paths }
}

/// A three-day ranked series for `fixture-player-1` on Lead.
private let threeDayHistory = """
{"instrument":"Solo_Guitar","accountId":"fixture-player-1","history":[
 {"snapshotDate":"2026-09-25","adjustedSkillRank":9,"weightedRank":9,"fcRateRank":9,
  "totalScoreRank":9,"maxScorePercentRank":9,"totalScore":88000000,"rankedAccountCount":500},
 {"snapshotDate":"2026-09-26","adjustedSkillRank":7,"weightedRank":7,"fcRateRank":7,
  "totalScoreRank":7,"maxScorePercentRank":7,"totalScore":88500000,"rankedAccountCount":501},
 {"snapshotDate":"2026-09-27","adjustedSkillRank":4,"weightedRank":4,"fcRateRank":4,
  "totalScoreRank":4,"maxScorePercentRank":4,"totalScore":89500000,"rankedAccountCount":502}]}
"""

// MARK: - Accessibility and motion

@Test func chartDescriptorsNarrateEverySnapshotAndBand() throws {
    let history = try JSONDecoder().decode(PlayerRankHistory.self, from: Data(threeDayHistory.utf8))
    let combined = RankHistoryDescriptor(points: history.rankedChronological, instrument: .lead)
        .makeChartDescriptor()
    #expect(combined.title == "Lead rank history")
    #expect(combined.series.map(\.name) == ["Total score", "Total Score rank"])
    #expect(combined.series.allSatisfy { $0.dataPoints.count == 3 })
    #expect(combined.additionalAxes.count == 1, "The rank line keeps its own axis")
    #expect(combined.summary?.contains("Latest rank 4, up 5 places") == true)
    let bands = PercentileDescriptor(
        buckets: [PlayerPercentileBucket(topPercent: 1, count: 3)], instrument: .bass
    ).makeChartDescriptor()
    #expect(bands.summary == "3 placed songs across 1 bands.")
    let placement = try #require(bands.xAxis as? AXCategoricalDataAxisDescriptor)
    #expect(placement.categoryOrder == ["Top 1%"])
}

@Test func chartMotionHonoursSystemAndAppReduceMotion() {
    #expect(ChartMotion(system: false, app: false).animation == ChartMotion.duration)
    #expect(ChartMotion(system: true, app: false).animation == nil)
    #expect(ChartMotion(system: false, app: true).animation == nil)
}

// MARK: - Quick Links spoken titles

@Test func graphQuickLinksShowShortTitlesButSpeakTheInstrument() {
    let nested = QuickLinkSection(
        id: "rank-history:Solo_Guitar", title: "Rank History",
        icon: .system("chart.line.uptrend.xyaxis"), depth: 1, spokenTitle: "Lead Rank History"
    )
    #expect(nested.title == "Rank History")
    #expect(nested.accessibilityTitle == "Lead Rank History")
    #expect(QuickLinkSection(id: "global", title: "Global Statistics").accessibilityTitle
        == "Global Statistics")
}

/// Each rank-history snapshot reads its rank and Total Score (VoiceOver otherwise
/// reads Swift Charts' plotted index range, "0 to 1").
@MainActor
@Test func rankHistoryBarsSpeakRankAndTotalScore() {
    let point = RankHistoryCharts.Point(
        id: "2026-09-27", index: 6, label: "9/27/26", rank: 4, value: 89_400_000, rankedAccountCount: 506
    )
    #expect(RankHistoryCharts.accessibilityValue(point) == "Rank 4 of 506, total score 89,400,000")
    let unranked = RankHistoryCharts.Point(
        id: "2026-09-26", index: 5, label: "9/26/26", rank: 12, value: 1_000, rankedAccountCount: nil
    )
    #expect(RankHistoryCharts.accessibilityValue(unranked) == "Rank 12, total score 1,000")
    // The chart is one adjustable element (Duo hit area, Lane A11Y4): its value reads the
    // visible page's snapshots, oldest first.
    #expect(RankHistoryCharts.accessibilityValue(page: [unranked, point])
        == "9/26/26: Rank 12, total score 1,000; 9/27/26: Rank 4 of 506, total score 89,400,000")
}
#endif

#if os(iOS)
import Foundation
import Testing
import UIKit
@testable import FestivalCore
@testable import FestivalUI

@Suite("PlayerProfileChartsTests")
@MainActor
struct PlayerProfileChartsTests {
    @Test("Percentile table fitting heights ignore the currently hidden row prefix")
    func percentileTableMeasuresEveryRowWhileOnlyOneIsVisible() {
        let buckets = [
            PlayerPercentileBucket(topPercent: 1, count: 3),
            PlayerPercentileBucket(topPercent: 10, count: 5),
            PlayerPercentileBucket(topPercent: 50, count: 2),
        ]
        let table = UKPlayerPercentileTableCardView(
            buckets: buckets, instrument: .lead,
            linkFilter: { $0 }, onSelect: { _ in }
        )
        table.traitOverrides.preferredContentSizeCategory =
            .accessibilityExtraExtraExtraLarge
        table.translatesAutoresizingMaskIntoConstraints = true
        table.frame = CGRect(x: 0, y: 0, width: 456, height: 1_000)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 956, height: 1_200))
        window.addSubview(table)
        window.makeKeyAndVisible()
        defer {
            table.removeFromSuperview()
            window.isHidden = true
        }

        table.setVisibleRowCount(nil)
        window.layoutIfNeeded()
        let allRows = table.fittingHeights(width: 456)
        table.setVisibleRowCount(1)
        window.layoutIfNeeded()
        let oneVisible = table.fittingHeights(width: 456)

        func visibleBands(_ view: UIView) -> [UIView] {
            guard !view.isHidden else { return [] }
            if view.accessibilityIdentifier?.hasPrefix("fst.player.percentile-row.") == true { return [view] }
            return view.subviews.flatMap(visibleBands)
        }
        let visible = visibleBands(table)
        #expect(visible.count == 1)
        #expect(visible.first?.isAccessibilityElement == true && visible.first?.accessibilityValue == "3 songs")
        #expect(visible.first?.accessibilityTraits.contains(.button) == true)
        #expect(oneVisible.header == allRows.header)
        #expect(oneVisible.separator == allRows.separator)
        #expect(
            oneVisible.rows == allRows.rows,
            "hidden percentile rows measured \(oneVisible.rows), expected \(allRows.rows)"
        )
    }
}
#endif
