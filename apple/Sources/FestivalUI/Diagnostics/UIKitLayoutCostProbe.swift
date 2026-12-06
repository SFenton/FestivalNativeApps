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
        case songCellConfigure
        case songCellPreferredHeight
        case songRowConfigure
        case songRowLayoutBuild
        case songRowSubviewAdd
        case songRowSubviewRemove
        case songPreferredHeightMatch
        case artworkSpinnerStart
        case artworkPrefetchAsked
        case artworkPrefetchStarted
        case songsArtworkLookahead
        case songPulseLayout
        case songsChromeUpdate
        case songsVisibleRowCheck
        case songsSupplementaryCheck
        case songsRecompute
        case formBuild
        case suggestionGeneration
        case suggestionListUpdate
        case suggestionCardBuild
        case suggestionVisibleScan
        case suggestionWarmupCancellation
        case notificationChipWidthMismatch
        case notificationContentOverflow
        case notificationPostFitRebind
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
        var songCellConfigures = 0
        var songCellConfigureNanoseconds: UInt64 = 0
        var songCellPreferredHeights = 0
        var songCellPreferredHeightNanoseconds: UInt64 = 0
        var songRowConfigures = 0
        var songRowConfigureNanoseconds: UInt64 = 0
        var songRowLayoutBuilds = 0
        var songRowSubviewAdds = 0
        var songRowSubviewRemoves = 0
        var songPreferredHeightMatches = 0
        var artworkSpinnerStarts = 0
        var artworkPrefetchAsked = 0
        var artworkPrefetchStarted = 0
        var songArtworkLookaheads = 0
        var songArtworkLookaheadNanoseconds: UInt64 = 0
        var songPulseLayouts = 0
        var songPulseLayoutNanoseconds: UInt64 = 0
        var songsChromeUpdates = 0
        var songsChromeNanoseconds: UInt64 = 0
        var songsVisibleRowChecks = 0
        var songsSupplementaryChecks = 0
        var songsRecomputes = 0
        var songsRecomputeNanoseconds: UInt64 = 0
        var formBuilds = 0
        var formBuildNanoseconds: UInt64 = 0
        var suggestionGenerations = 0
        var suggestionGenerationNanoseconds: UInt64 = 0
        var suggestionListUpdates = 0
        var suggestionListUpdateNanoseconds: UInt64 = 0
        var suggestionCardBuilds = 0
        var suggestionCardBuildNanoseconds: UInt64 = 0
        var suggestionVisibleScans = 0
        var suggestionVisibleScanNanoseconds: UInt64 = 0
        var suggestionWarmupCancellations = 0
        var notificationChipWidthMismatches = 0
        var notificationContentOverflows = 0
        var notificationPostFitRebinds = 0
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
            "songs_cell_configures=\(values.songCellConfigures)",
            "songs_cell_configure_ms=\(milliseconds(values.songCellConfigureNanoseconds))",
            "songs_preferred_checks=\(values.songCellPreferredHeights)",
            "songs_preferred_ms=\(milliseconds(values.songCellPreferredHeightNanoseconds))",
            "songs_preferred_matches=\(values.songPreferredHeightMatches)",
            "songs_row_configures=\(values.songRowConfigures)",
            "songs_row_configure_ms=\(milliseconds(values.songRowConfigureNanoseconds))",
            "songs_row_builds=\(values.songRowLayoutBuilds)",
            "songs_subview_adds=\(values.songRowSubviewAdds)",
            "songs_subview_removes=\(values.songRowSubviewRemoves)",
            "artwork_spinner_starts=\(values.artworkSpinnerStarts)",
            "artwork_prefetch_asked=\(values.artworkPrefetchAsked)",
            "artwork_prefetch_started=\(values.artworkPrefetchStarted)",
            "songs_artwork_lookaheads=\(values.songArtworkLookaheads)",
            "songs_artwork_lookahead_ms=\(milliseconds(values.songArtworkLookaheadNanoseconds))",
            "songs_pulse_layouts=\(values.songPulseLayouts)",
            "songs_pulse_ms=\(milliseconds(values.songPulseLayoutNanoseconds))",
            "songs_chrome_updates=\(values.songsChromeUpdates)",
            "songs_chrome_ms=\(milliseconds(values.songsChromeNanoseconds))",
            "songs_visible_checks=\(values.songsVisibleRowChecks)",
            "songs_supplementary_checks=\(values.songsSupplementaryChecks)",
            "songs_recomputes=\(values.songsRecomputes)",
            "songs_recompute_ms=\(milliseconds(values.songsRecomputeNanoseconds))",
            "form_builds=\(values.formBuilds)",
            "form_build_ms=\(milliseconds(values.formBuildNanoseconds))",
            "suggestions_generations=\(values.suggestionGenerations)",
            "suggestions_generation_ms=\(milliseconds(values.suggestionGenerationNanoseconds))",
            "suggestions_list_updates=\(values.suggestionListUpdates)",
            "suggestions_list_update_ms=\(milliseconds(values.suggestionListUpdateNanoseconds))",
            "suggestions_card_builds=\(values.suggestionCardBuilds)",
            "suggestions_card_build_ms=\(milliseconds(values.suggestionCardBuildNanoseconds))",
            "suggestions_visible_scans=\(values.suggestionVisibleScans)",
            "suggestions_visible_scan_ms=\(milliseconds(values.suggestionVisibleScanNanoseconds))",
            "suggestions_warmup_cancellations=\(values.suggestionWarmupCancellations)",
            "notification_chip_width_mismatches=\(values.notificationChipWidthMismatches)",
            "notification_content_overflows=\(values.notificationContentOverflows)",
            "notification_post_fit_rebinds=\(values.notificationPostFitRebinds)",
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
        case .songCellConfigure:
            values.songCellConfigures += 1
            values.songCellConfigureNanoseconds += nanoseconds
        case .songCellPreferredHeight:
            values.songCellPreferredHeights += 1
            values.songCellPreferredHeightNanoseconds += nanoseconds
        case .songRowConfigure:
            values.songRowConfigures += 1
            values.songRowConfigureNanoseconds += nanoseconds
        case .songRowLayoutBuild:
            values.songRowLayoutBuilds += 1
        case .songRowSubviewAdd:
            values.songRowSubviewAdds += 1
        case .songRowSubviewRemove:
            values.songRowSubviewRemoves += 1
        case .songPreferredHeightMatch:
            values.songPreferredHeightMatches += 1
        case .artworkSpinnerStart:
            values.artworkSpinnerStarts += 1
        case .artworkPrefetchAsked:
            values.artworkPrefetchAsked += 1
        case .artworkPrefetchStarted:
            values.artworkPrefetchStarted += 1
        case .songsArtworkLookahead:
            values.songArtworkLookaheads += 1
            values.songArtworkLookaheadNanoseconds += nanoseconds
        case .songPulseLayout:
            values.songPulseLayouts += 1
            values.songPulseLayoutNanoseconds += nanoseconds
        case .songsChromeUpdate:
            values.songsChromeUpdates += 1
            values.songsChromeNanoseconds += nanoseconds
        case .songsVisibleRowCheck:
            values.songsVisibleRowChecks += 1
        case .songsSupplementaryCheck:
            values.songsSupplementaryChecks += 1
        case .songsRecompute:
            values.songsRecomputes += 1
            values.songsRecomputeNanoseconds += nanoseconds
        case .formBuild:
            values.formBuilds += 1
            values.formBuildNanoseconds += nanoseconds
        case .suggestionGeneration:
            values.suggestionGenerations += 1
            values.suggestionGenerationNanoseconds += nanoseconds
        case .suggestionListUpdate:
            values.suggestionListUpdates += 1
            values.suggestionListUpdateNanoseconds += nanoseconds
        case .suggestionCardBuild:
            values.suggestionCardBuilds += 1
            values.suggestionCardBuildNanoseconds += nanoseconds
        case .suggestionVisibleScan:
            values.suggestionVisibleScans += 1
            values.suggestionVisibleScanNanoseconds += nanoseconds
        case .suggestionWarmupCancellation:
            values.suggestionWarmupCancellations += 1
        case .notificationChipWidthMismatch:
            values.notificationChipWidthMismatches += 1
        case .notificationContentOverflow:
            values.notificationContentOverflows += 1
        case .notificationPostFitRebind:
            values.notificationPostFitRebinds += 1
        }
    }
}
#endif
