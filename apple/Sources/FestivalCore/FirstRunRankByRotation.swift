import Foundation

/// Fake-clock rotation state for the experimental-metrics first-run picker.
///
/// Reflows change the visible prefix without discarding the logical selection. A trim displays
/// Adjusted until the selected metric fits again; the next tick or a tap replaces that selection.
public struct FirstRunRankByRotation: Equatable, Sendable {
    /// Experimental metrics in the web's visible Rank By order.
    public static let metrics = RankingMetric.menuOrder.filter(\.isExperimental)
    /// Time between automatic selections, in milliseconds.
    public static let intervalMilliseconds = 5_000

    /// The logical selection, retained while a reflow trims it out of view.
    public private(set) var selection: RankingMetric
    /// Number of currently visible metric rows.
    public private(set) var visibleCount: Int
    /// Next scheduled selection time; nil while held or with fewer than two visible rows.
    public private(set) var nextTickMilliseconds: Int?
    private var held = false

    /// Creates a new picker at Adjusted.
    ///
    /// - Parameters:
    ///   - visibleCount: Number of leading metric rows that fit.
    ///   - nowMilliseconds: Clock reading used to arm the first tick.
    public init(visibleCount: Int = metrics.count, nowMilliseconds: Int = 0) {
        self.visibleCount = min(max(0, visibleCount), Self.metrics.count)
        selection = .adjusted
        nextTickMilliseconds = self.visibleCount > 1
            ? max(0, nowMilliseconds) + Self.intervalMilliseconds
            : nil
    }

    /// The selection announced and drawn in the visible rows.
    public var visibleSelection: RankingMetric {
        visibleMetrics.contains(selection) ? selection : .adjusted
    }

    /// The selected metric retained by the demo state.
    public var logicalSelection: RankingMetric { selection }
    /// Currently displayed prefix of the experimental-metric order.
    public var visibleMetrics: [RankingMetric] { Array(Self.metrics.prefix(visibleCount)) }

    /// Advances once if the interval has elapsed.
    ///
    /// Late callbacks never catch up: the next deadline is one fresh interval from `now`.
    ///
    /// - Parameter nowMilliseconds: Current fake-clock reading.
    /// - Returns: Whether the visible selection changed.
    @discardableResult
    public mutating func advance(nowMilliseconds: Int) -> Bool {
        guard !held, let deadline = nextTickMilliseconds,
              nowMilliseconds >= deadline, visibleMetrics.count > 1 else {
            return false
        }
        let before = visibleSelection
        let current = visibleMetrics.firstIndex(of: before) ?? 0
        selection = visibleMetrics[(current + 1) % visibleMetrics.count]
        nextTickMilliseconds = max(0, nowMilliseconds) + Self.intervalMilliseconds
        return true
    }

    /// Updates a row trim or expansion, rearming only when the row count changed.
    ///
    /// - Parameters:
    ///   - count: Number of leading rows that now fit.
    ///   - nowMilliseconds: Current fake-clock reading.
    /// - Returns: Whether the geometry change altered the visible count.
    @discardableResult
    public mutating func setVisibleCount(_ count: Int, nowMilliseconds: Int) -> Bool {
        let newCount = min(max(0, count), Self.metrics.count)
        guard newCount != visibleCount else { return false }
        visibleCount = newCount
        rearm(nowMilliseconds: nowMilliseconds)
        return true
    }

    /// Selects a visible metric and starts a fresh dwell interval.
    ///
    /// - Parameters:
    ///   - metric: Metric corresponding to the tapped row.
    ///   - nowMilliseconds: Current fake-clock reading.
    /// - Returns: Whether the metric was visible and accepted.
    @discardableResult
    public mutating func select(_ metric: RankingMetric, nowMilliseconds: Int) -> Bool {
        guard visibleMetrics.contains(metric) else { return false }
        selection = metric
        rearm(nowMilliseconds: nowMilliseconds)
        return true
    }

    /// Stops automatic selection without moving or discarding the current value.
    public mutating func hold() {
        held = true
        nextTickMilliseconds = nil
    }

    /// Resumes with a fresh interval, never a catch-up tick.
    ///
    /// - Parameter nowMilliseconds: Current fake-clock reading.
    public mutating func resume(nowMilliseconds: Int) {
        held = false
        rearm(nowMilliseconds: nowMilliseconds)
    }

    /// Returns the picker to Adjusted with a fresh interval.
    ///
    /// - Parameter nowMilliseconds: Current fake-clock reading.
    public mutating func reset(nowMilliseconds: Int) {
        selection = .adjusted
        rearm(nowMilliseconds: nowMilliseconds)
    }

    private mutating func rearm(nowMilliseconds: Int) {
        nextTickMilliseconds = !held && visibleCount > 1
            ? max(0, nowMilliseconds) + Self.intervalMilliseconds
            : nil
    }
}
