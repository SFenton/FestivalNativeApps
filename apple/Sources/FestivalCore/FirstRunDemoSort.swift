import Foundation

// MARK: - First-run sort policy

/// One labelled mode in an interactive first-run sort demo.
public struct FirstRunSortDemoMode: Equatable, Sendable {
    public let id: String
    public let label: String

    /// Creates a mode.
    ///
    /// - Parameters:
    ///   - id: Stable identifier used by test IDs.
    ///   - label: Visible and spoken mode name.
    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}

/// One measured composition rung for an interactive first-run sort demo.
public struct FirstRunSortDemoRung: Equatable, Sendable {
    public let id: String
    public let modeCount: Int
    public let showsHint: Bool
    public let showsDirection: Bool

    /// Creates a measured composition rung.
    ///
    /// - Parameters:
    ///   - id: Test-visible rung name.
    ///   - modeCount: Number of contiguous modes to draw.
    ///   - showsHint: Whether the mode hint is part of the composition.
    ///   - showsDirection: Whether the direction control is present.
    public init(id: String, modeCount: Int, showsHint: Bool, showsDirection: Bool) {
        self.id = id
        self.modeCount = max(0, modeCount)
        self.showsHint = showsHint
        self.showsDirection = showsDirection
    }
}

/// Render-independent inputs for a local-only first-run sort demonstration.
public struct FirstRunSortDemoConfiguration: Equatable, Sendable {
    public let idPrefix: String
    public let modes: [FirstRunSortDemoMode]
    public let initialModeID: String
    public let initialAscending: Bool
    public let modeHeading: String
    public let modeHint: String
    public let directionHeading: String
    public let ascendingDetail: String
    public let descendingDetail: String

    /// Score History's web-parity sort demo configuration.
    public static let playerHistory = FirstRunSortDemoConfiguration(
        idPrefix: "fst.first-run.demo.playerhistory-sort",
        modes: PlayerScoreSortMode.allCases.map {
            FirstRunSortDemoMode(id: $0.rawValue, label: $0.label)
        },
        initialModeID: PlayerScoreHistorySort.defaultMode.rawValue,
        initialAscending: PlayerScoreHistorySort.defaultAscending,
        modeHeading: "Mode",
        modeHint: "Choose which property to sort your score history by.",
        directionHeading: "Sort Direction",
        ascendingDetail: "Ascending (oldest first, low–high)",
        descendingDetail: "Descending (newest first, high–low)"
    )

    /// Creates a local first-run sort configuration.
    public init(
        idPrefix: String, modes: [FirstRunSortDemoMode], initialModeID: String,
        initialAscending: Bool, modeHeading: String, modeHint: String,
        directionHeading: String, ascendingDetail: String, descendingDetail: String
    ) {
        self.idPrefix = idPrefix
        self.modes = modes
        self.initialModeID = initialModeID
        self.initialAscending = initialAscending
        self.modeHeading = modeHeading
        self.modeHint = modeHint
        self.directionHeading = directionHeading
        self.ascendingDetail = ascendingDetail
        self.descendingDetail = descendingDetail
    }

    /// Returns a contiguous window containing the selected mode.
    ///
    /// - Parameters:
    ///   - selectedID: Selected mode identifier.
    ///   - count: Maximum number of modes to return.
    /// - Returns: A contiguous source-order window that contains the selection.
    public func visibleModes(selectedID: String, count: Int) -> [FirstRunSortDemoMode] {
        guard let selected = modes.firstIndex(where: { $0.id == selectedID }) else {
            return Array(modes.prefix(max(0, count)))
        }
        let capacity = min(modes.count, max(0, count))
        guard capacity > 0 else { return [] }
        guard capacity < modes.count else { return modes }
        let start = selected < capacity ? 0 : selected - capacity + 1
        return Array(modes[start...(start + capacity - 1)])
    }

    /// The web-parity fit ladder: fewer modes with Direction, then the selected row alone.
    public var rungs: [FirstRunSortDemoRung] {
        var result = [
            FirstRunSortDemoRung(id: "R1", modeCount: modes.count, showsHint: true, showsDirection: true),
            FirstRunSortDemoRung(id: "R2", modeCount: modes.count, showsHint: false, showsDirection: true),
        ]
        if modes.count > 1 {
            for count in stride(from: modes.count - 1, through: 1, by: -1) {
                result.append(FirstRunSortDemoRung(
                    id: "R\(result.count + 1)", modeCount: count,
                    showsHint: false, showsDirection: true
                ))
            }
        }
        result.append(FirstRunSortDemoRung(
            id: "R\(result.count + 1)", modeCount: 1, showsHint: false, showsDirection: false
        ))
        return result
    }
}

/// Pure input policy shared by first-run radio rows and direction buttons.
public enum FirstRunDemoPress {
    /// Maximum distance a touch can move and still commit a control.
    public static let commitSlop: Double = 12

    /// Whether a touch moved no farther than the web's press commit gate.
    ///
    /// - Parameters:
    ///   - horizontal: Horizontal displacement from touch-down.
    ///   - vertical: Vertical displacement from touch-down.
    ///   - slop: Maximum commit distance in points.
    /// - Returns: `true` when the touch should commit on release.
    public static func commits(
        horizontal: Double, vertical: Double, slop: Double = commitSlop
    ) -> Bool {
        horizontal * horizontal + vertical * vertical <= slop * slop
    }
}
