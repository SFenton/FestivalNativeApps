#if DEBUG && os(iOS)
import Foundation

/// Opt-in counts and wall time for UIKit cell, row and marquee work exercised by
/// the existing performance autorun. It is disabled unless
/// `FST_PERF_UIKIT_COSTS=1` is present at launch.
@MainActor
enum UIKitLayoutCostProbe {
    /// A measured operation in the bounded UIKit performance experiment.
    enum Operation {
        case marqueeBitmapBuild
        case leaderboardCellConfigure
        case leaderboardCellLayoutBuild
        case rankingRowApply
        case rankingRowArrange
        case columnTemplateApply
        case columnConstraintUpdate
    }

    /// A monotonic start marker for one enabled operation.
    struct Measurement {
        fileprivate let operation: Operation
        fileprivate let startNanoseconds: UInt64
    }

    /// A copy of the counters since the last reset.
    struct Snapshot: Equatable {
        var marqueeBitmapBuilds = 0
        var marqueeBitmapNanoseconds: UInt64 = 0
        var leaderboardCellConfigures = 0
        var leaderboardCellConfigureNanoseconds: UInt64 = 0
        var leaderboardCellLayoutBuilds = 0
        var leaderboardCellLayoutNanoseconds: UInt64 = 0
        var rankingRowApplies = 0
        var rankingRowApplyNanoseconds: UInt64 = 0
        var rankingRowArranges = 0
        var rankingRowArrangeNanoseconds: UInt64 = 0
        var columnTemplateApplies = 0
        var columnTemplateNanoseconds: UInt64 = 0
        var columnConstraintUpdates = 0
    }

    private static let environmentEnabled =
        ProcessInfo.processInfo.environment["FST_PERF_UIKIT_COSTS"] == "1"
    private static var testingEnabled = false
    private static var values = Snapshot()

    /// Whether measuring is currently enabled.
    static var isEnabled: Bool { environmentEnabled || testingEnabled }

    /// Starts a synchronous main-thread measurement when the opt-in is active.
    ///
    /// - Parameter operation: The operation to count and time.
    /// - Returns: A marker, or nil while the probe is disabled.
    static func begin(_ operation: Operation) -> Measurement? {
        guard isEnabled else { return nil }
        return Measurement(operation: operation, startNanoseconds: DispatchTime.now().uptimeNanoseconds)
    }

    /// Finishes an enabled measurement.
    ///
    /// - Parameter measurement: The marker returned by ``begin(_:)``.
    static func end(_ measurement: Measurement?) {
        guard let measurement, isEnabled else { return }
        record(
            measurement.operation,
            nanoseconds: DispatchTime.now().uptimeNanoseconds - measurement.startNanoseconds
        )
    }

    /// Counts a cheap operation for which no wall-time sample is needed.
    ///
    /// - Parameter operation: The operation to count.
    static func record(_ operation: Operation) {
        record(operation, nanoseconds: 0)
    }

    /// Clears every counter.
    static func reset() {
        values = Snapshot()
    }

    /// The counters since the last reset.
    static var snapshot: Snapshot { values }

    /// Numeric-only `key=value` fields for an existing `FSTPERF` row.
    static var summary: String {
        guard isEnabled else { return "" }
        func milliseconds(_ nanoseconds: UInt64) -> String {
            PerfFormat.number(Double(nanoseconds) / 1_000_000)
        }
        return [
            "ui_bitmap_builds=\(values.marqueeBitmapBuilds)",
            "ui_bitmap_ms=\(milliseconds(values.marqueeBitmapNanoseconds))",
            "ui_cell_configures=\(values.leaderboardCellConfigures)",
            "ui_cell_configure_ms=\(milliseconds(values.leaderboardCellConfigureNanoseconds))",
            "ui_cell_builds=\(values.leaderboardCellLayoutBuilds)",
            "ui_cell_build_ms=\(milliseconds(values.leaderboardCellLayoutNanoseconds))",
            "ui_row_applies=\(values.rankingRowApplies)",
            "ui_row_apply_ms=\(milliseconds(values.rankingRowApplyNanoseconds))",
            "ui_row_arranges=\(values.rankingRowArranges)",
            "ui_row_arrange_ms=\(milliseconds(values.rankingRowArrangeNanoseconds))",
            "ui_column_checks=\(values.columnTemplateApplies)",
            "ui_column_ms=\(milliseconds(values.columnTemplateNanoseconds))",
            "ui_column_updates=\(values.columnConstraintUpdates)",
        ].joined(separator: " ")
    }

    /// Enables the probe for a serialized hosted test.
    static func beginTesting() {
        testingEnabled = true
        reset()
    }

    /// Disables the test override and clears its counters.
    static func endTesting() {
        testingEnabled = false
        reset()
    }

    private static func record(_ operation: Operation, nanoseconds: UInt64) {
        guard isEnabled else { return }
        switch operation {
        case .marqueeBitmapBuild:
            values.marqueeBitmapBuilds += 1
            values.marqueeBitmapNanoseconds += nanoseconds
        case .leaderboardCellConfigure:
            values.leaderboardCellConfigures += 1
            values.leaderboardCellConfigureNanoseconds += nanoseconds
        case .leaderboardCellLayoutBuild:
            values.leaderboardCellLayoutBuilds += 1
            values.leaderboardCellLayoutNanoseconds += nanoseconds
        case .rankingRowApply:
            values.rankingRowApplies += 1
            values.rankingRowApplyNanoseconds += nanoseconds
        case .rankingRowArrange:
            values.rankingRowArranges += 1
            values.rankingRowArrangeNanoseconds += nanoseconds
        case .columnTemplateApply:
            values.columnTemplateApplies += 1
            values.columnTemplateNanoseconds += nanoseconds
        case .columnConstraintUpdate:
            values.columnConstraintUpdates += 1
        }
    }
}
#endif
