import Foundation

/// Value summaries for the Songs Filter's one-level drill-down rows.
public enum SongsFilterSummary {
    /// The value used while score choices cannot be edited.
    public static let unavailable = "Unavailable"

    /// Summarizes how many available bucket choices remain visible.
    ///
    /// - Parameters:
    ///   - excluded: Hidden bucket keys.
    ///   - available: Keys currently offered by the catalogue or player state.
    /// - Returns: "All", "None" or "\(shown) of \(total)".
    public static func buckets(excluded: Set<Int>, available: [Int]) -> String {
        let keys = Set(available)
        let hidden = excluded.intersection(keys).count
        if hidden == 0 { return "All" }
        if hidden == keys.count, !keys.isEmpty { return "None" }
        return "\(keys.count - hidden) of \(keys.count)"
    }

    /// Summarizes the independent Item Shop availability choices.
    ///
    /// - Parameter filter: Current availability draft.
    /// - Returns: "Any", one availability value, or "None".
    public static func shop(_ filter: SongShopFilter) -> String {
        switch (filter.available, filter.unavailable) {
        case (true, true): "Any"
        case (true, false): "Available"
        case (false, true): "Not Available"
        case (false, false): "None"
        }
    }

    /// Summarizes Double Bass support filtering.
    ///
    /// - Parameter general: Current public catalogue filter.
    /// - Returns: "Any", one support value, or "None".
    public static func doubleBass(_ general: SongGeneralFilter) -> String {
        switch (general.doubleBassSupported, general.doubleBassUnsupported) {
        case (true, true): "Any"
        case (true, false): "Supported"
        case (false, true): "Not Supported"
        case (false, false): "None"
        }
    }

    /// Summarizes global score and full-combo checks.
    ///
    /// - Parameters:
    ///   - filter: Current selected-player filter.
    ///   - visible: Settings-visible charts.
    ///   - overThreshold: Whether Over CHOpt Threshold is offered.
    /// - Returns: "Off" or enabled labels in ``SongScoreFilterKind/allCases`` order.
    public static func global(
        _ filter: SongPlayerScoreFilter, visible: [Instrument],
        overThreshold: Bool
    ) -> String {
        let visible = Set(visible)
        var labels = SongScoreFilterKind.allCases.compactMap { kind -> String? in
            guard filter.allVisible(kind, visibleInstruments: visible) else { return nil }
            return label(for: kind)
        }
        if overThreshold,
           filter.allVisibleOverThreshold(visibleInstruments: visible) {
            labels.append("Over CHOpt Threshold")
        }
        return labels.isEmpty ? "Off" : labels.joined(separator: ", ")
    }

    /// Counts charts carrying any individual score, full-combo or threshold choice.
    ///
    /// - Parameters:
    ///   - filter: Current selected-player filter.
    ///   - visible: Settings-visible charts.
    /// - Returns: "Off", "1 chart" or "\(n) charts".
    public static func individual(
        _ filter: SongPlayerScoreFilter, visible: [Instrument]
    ) -> String {
        let count = Set(visible).count { instrument in
            SongScoreFilterKind.allCases.contains { filter.contains($0, for: instrument) }
                || filter.containsOverThreshold(instrument)
        }
        return switch count {
        case 0: "Off"
        case 1: "1 chart"
        default: "\(count) charts"
        }
    }

    private static func label(for kind: SongScoreFilterKind) -> String {
        switch kind {
        case .missingScores: "Missing Scores"
        case .hasScores: "Has Scores"
        case .missingFCs: "Missing FCs"
        case .hasFCs: "Has FCs"
        }
    }
}
