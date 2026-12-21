import Accessibility
import CoreGraphics
import Foundation
import FestivalCore
import FestivalDesign

// Player-profile graphs (operator, 2026-09-28: "the profile page still has no
// graphs"). Ported from the web player page's per-instrument blocks
// (`FortniteFestivalWeb/src/pages/player/sections/InstrumentStatsSection.tsx`):
//
// - Rank history: the web's `RankHistoryChart` (metric `totalscore`, 30 days) —
//   one combined chart of Total Score bars plus a reversed global-rank line, with the
//   rank projected onto the value scale (`RankHistoryChartScale`), a swipeable window
//   and the web's four pagination buttons (`RankHistoryPaging`).
// - Percentiles: the web's percentile table (`PlayerPercentileTable.swift`); the Duo
//   carousel alone draws the same "Top N%" bands as a bar chart.
//
// Both are material cards following the instrument's own stats card (never nested
// glass), each registers a depth-1 Quick Link under its instrument, exposes an
// `AXChartDescriptor`, and animates only when Reduce Motion (system or the app's
// own override) is off. Data comes only from pure reads: the compact profile
// scores and `GET /api/rankings/{instrument}/{accountId}/history`.

// MARK: - Motion

/// True when either the system or the app's own Reduce Motion override is on.
struct ChartMotion {
    let system: Bool
    let app: Bool

    /// Apple chart paging timing, shared by both native renderers.
    static let duration = 0.35

    /// The data-change animation to use, or nil when motion is reduced.
    var animation: TimeInterval? { system || app ? nil : Self.duration }
}

// MARK: - PlayerRankHistoryCard

/// One instrument's 30-day Total Score rank history for the viewed account.
///
/// Shown like the web, only once ranked snapshots exist; a failed read shows an inline
/// retry card instead. While the read is in flight the card already holds the loaded
/// chart's place, so the chart's arrival does not push
/// every card below it down, and it measures its own width so the chart opens on its
/// final page size instead of resizing (and animating) on its first frame.
enum PlayerRankHistoryCard {

    /// The history read's states (also the page's preload result).
    enum Phase {
        case loading
        case failed(ServiceIssue)
        case loaded([PlayerRankHistorySnapshot])
    }

}

/// A one-way viewport threshold: build once a region is about a screen away and keep it.
enum NearViewport {
    /// Global distance below the top of the screen within which content is built.
    static var reach: CGFloat { 1_700 }

    /// Whether a region at `frame` (global) is within ``reach`` of the viewport.
    ///
    /// - Parameter frame: The placeholder's frame in window coordinates.
    /// - Returns: True when its content should be built.
    static func isNear(_ frame: CGRect) -> Bool {
        frame.minY < reach && frame.maxY > -reach
    }
}

/// The web's combined Rank History chart: value bars (leading value axis, each bar
/// coloured by its rank's place in the field) and the rank line (trailing, reversed
/// rank axis, bright blue with dots), one legend, a latest summary, and a swipeable window
/// of history (swipe a page at a time) with the web's four pagination buttons.
///
/// Ported from `pages/leaderboards/components/RankHistoryChart.tsx` + `GraphCard.tsx`
/// (`useChartPagination`). The native plot has one y scale, so ranks are projected into the
/// value range (`RankHistoryChartScale`); the trailing axis labels those positions as ranks.
///
/// One chart for every rank history (pattern `chart-date-axis`): the Player profile plots
/// an instrument's Total Score and Band Detail its Rank By metric (web `BandRankHistoryChart`).
enum RankHistoryCharts {

    /// Web `Colors.accentBlueBright` (#4C7DFF), the rank line and its dots.
    static let rankLineColor = BrandColor(red: 76 / 255, green: 125 / 255, blue: 1)
    /// Width reserved for the two y-axis label columns when sizing the page.
    static let axisOverhead: CGFloat = 96
    /// Plot height.
    static let plotHeight: CGFloat = 220
    /// Pager row height (44 pt buttons).
    static let pagerHeight: CGFloat = 44
    /// Width beside the plot inside the card: glass row insets (16 + 16) and the two
    /// rotated axis titles with their spacing (16 + 2 + 2 + 16).
    static let cardChrome: CGFloat = 68

    /// The plot's width inside a card of `cardWidth`, or 0 when not yet measured.
    ///
    /// - Parameter cardWidth: Rank History card width.
    /// - Returns: The chart's expected width.
    static func chartWidth(forCardWidth cardWidth: CGFloat) -> CGFloat {
        cardWidth > cardChrome ? cardWidth - cardChrome : 0
    }

    struct Point: Identifiable, Equatable {
        let id: String
        /// Position in the whole series: the x value, so paging only slides the window.
        let index: Int
        let label: String
        let rank: Int
        let value: Double
        let rankedAccountCount: Int?
        /// False when the snapshot had no value (drawn as 0, left out of the summary).
        var hasValue = true
    }

    /// A player's snapshots as plotted points (Total Score bars, Total Score rank line).
    ///
    /// - Parameter snapshots: Ranked snapshots, oldest first.
    /// - Returns: One point per snapshot.
    nonisolated static func points(_ snapshots: [PlayerRankHistorySnapshot]) -> [Point] {
        snapshots.enumerated().map { index, point in
            Point(
                id: point.snapshotDate, index: index, label: RankHistoryChartFormat.axisDate(point.snapshotDate),
                rank: point.totalScoreRank, value: Double(point.totalScore ?? 0),
                rankedAccountCount: point.rankedAccountCount, hasValue: point.totalScore != nil
            )
        }
    }

    /// A band's snapshots as plotted points for a Rank By metric (web
    /// `toRankHistoryChartPoint`): the metric's value and rank, coloured against the
    /// ranked-team count.
    ///
    /// - Parameters:
    ///   - snapshots: Snapshots ranked for the metric, oldest first.
    ///   - metric: Rank By metric.
    ///   - totalRankedTeams: The current board's team count, used when a snapshot has
    ///     none and its rank fits within it (never "#3 of 2" for an older, larger board).
    /// - Returns: One point per snapshot.
    nonisolated static func points(
        _ snapshots: [BandRankHistoryEntry], metric: BandRankingMetric, totalRankedTeams: Int?
    ) -> [Point] {
        snapshots.enumerated().map { index, point in
            let value = point.chartValue(for: metric)
            let rank = point.rank(for: metric)
            let fallback = totalRankedTeams.flatMap { $0 >= rank ? $0 : nil }
            return Point(
                id: point.snapshotDate, index: index, label: RankHistoryChartFormat.axisDate(point.snapshotDate),
                rank: rank, value: value ?? 0,
                rankedAccountCount: point.totalRankedTeams ?? fallback, hasValue: value != nil
            )
        }
    }

    // MARK: Chart

    /// Bar fill: the web's `rankColor(rank, rankedAccounts)` red→green field placement.
    ///
    /// - Parameter point: One snapshot.
    /// - Returns: Opaque colour for the bar.
    static func barColor(_ point: Point) -> BrandColor {
        let rgb = RankHistoryChartFormat.rankColor(rank: point.rank, totalAccounts: point.rankedAccountCount)
        return BrandColor(red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255)
    }

    // MARK: Pagination

    /// One snapshot's rank (of N) and value, as the chart element reads it.
    ///
    /// - Parameters:
    ///   - point: One plotted snapshot.
    ///   - kind: What the bars measure.
    /// - Returns: For example "Rank 4 of 506, total score 89,400,000".
    nonisolated static func accessibilityValue(_ point: Point, kind: RankHistoryValueKind = .playerTotalScore) -> String {
        let field = point.rankedAccountCount.map { " of \($0.formatted())" } ?? ""
        let value = point.hasValue ? ", \(kind.inlineName) \(kind.text(point.value))" : ""
        return "Rank \(point.rank.formatted())\(field)\(value)"
    }

    /// The chart element's value: each visible snapshot's date, rank and value,
    /// oldest first.
    ///
    /// - Parameters:
    ///   - page: The snapshots in the plot now.
    ///   - kind: What the bars measure.
    /// - Returns: "9/26/26: Rank 12, total score 1,000; 9/27/26: Rank 4 of 506, …".
    nonisolated static func accessibilityValue(page: [Point], kind: RankHistoryValueKind = .playerTotalScore) -> String {
        page.map { "\($0.label): \(accessibilityValue($0, kind: kind))" }.joined(separator: "; ")
    }

}

// MARK: - Audio Graph descriptors

/// VoiceOver Audio Graph for the combined chart: value bars and the rank line as two
/// series over the same date categories.
struct RankHistoryDescriptor {
    let points: [RankHistoryCharts.Point]
    let valueKind: RankHistoryValueKind
    let title: String

    /// A player instrument's Total Score descriptor.
    ///
    /// - Parameters:
    ///   - points: Ranked snapshots, oldest first.
    ///   - instrument: Chart instrument.
    init(points: [PlayerRankHistorySnapshot], instrument: Instrument) {
        self.init(
            points: RankHistoryCharts.points(points), valueKind: .playerTotalScore,
            title: "\(instrument.label) rank history"
        )
    }

    /// Any chart's descriptor.
    ///
    /// - Parameters:
    ///   - points: Plotted snapshots, oldest first.
    ///   - valueKind: What the bars measure.
    ///   - title: Chart title, e.g. "Band rank history".
    init(points: [RankHistoryCharts.Point], valueKind: RankHistoryValueKind, title: String) {
        self.points = points
        self.valueKind = valueKind
        self.title = title
    }

    /// The value series name in sentence case: "Total score", "FC rate", ….
    private var valueName: String { valueKind.sentenceName }

    func makeChartDescriptor() -> AXChartDescriptor {
        let ranks = points.map { Double($0.rank) }
        let top = points.map(\.value).max() ?? 0
        let kind = valueKind
        let xAxis = AXCategoricalDataAxisDescriptor(
            title: "Date", categoryOrder: points.map(\.id)
        )
        let yAxis = AXNumericDataAxisDescriptor(
            title: valueName, range: 0...(top > 0 ? top : 1), gridlinePositions: []
        ) { kind.text($0) }
        let rankAxis = AXNumericDataAxisDescriptor(
            title: kind.rankName.prefix(1).uppercased() + kind.rankName.dropFirst(),
            range: (ranks.min() ?? 0)...(max(ranks.max() ?? 1, (ranks.min() ?? 0) + 1)),
            gridlinePositions: []
        ) { "Rank \(Int($0).formatted())" }
        let valueSeries = AXDataSeriesDescriptor(
            name: valueName, isContinuous: false,
            dataPoints: points.map { AXDataPoint(x: $0.id, y: $0.value) }
        )
        let rankSeries = AXDataSeriesDescriptor(
            name: kind.rankSeriesName, isContinuous: true,
            dataPoints: points.map { AXDataPoint(x: $0.id, y: Double($0.rank)) }
        )
        return AXChartDescriptor(
            title: title,
            summary: rankSummary(points),
            xAxis: xAxis, yAxis: yAxis, additionalAxes: [rankAxis], series: [valueSeries, rankSeries]
        )
    }

    /// First-to-latest movement, where a lower rank number is better.
    private func rankSummary(_ points: [RankHistoryCharts.Point]) -> String {
        guard let first = points.first, let last = points.last else { return "No snapshots" }
        let delta = first.rank - last.rank
        let trend = delta > 0 ? "up \(delta.formatted()) places"
            : delta < 0 ? "down \((-delta).formatted()) places" : "unchanged"
        return "\(points.count) daily snapshots. Latest rank \(last.rank.formatted()), \(trend)."
    }
}

/// VoiceOver Audio Graph for the percentile bands.
struct PercentileDescriptor {
    let buckets: [PlayerPercentileBucket]
    let instrument: Instrument

    func makeChartDescriptor() -> AXChartDescriptor {
        let labels = buckets.map(PlayerPercentileTableCard.label)
        let total = buckets.reduce(0) { $0 + $1.count }
        let xAxis = AXCategoricalDataAxisDescriptor(title: "Placement", categoryOrder: labels)
        let yAxis = AXNumericDataAxisDescriptor(
            title: "Songs", range: 0...Double(buckets.map(\.count).max() ?? 1),
            gridlinePositions: []
        ) { "\(Int($0).formatted()) songs" }
        let series = AXDataSeriesDescriptor(
            name: "Songs", isContinuous: false,
            dataPoints: buckets.map {
                AXDataPoint(x: PlayerPercentileTableCard.label($0), y: Double($0.count))
            }
        )
        return AXChartDescriptor(
            title: "\(instrument.label) percentile distribution",
            summary: "\(total.formatted()) placed songs across \(buckets.count) bands.",
            xAxis: xAxis, yAxis: yAxis, additionalAxes: [], series: [series]
        )
    }
}
