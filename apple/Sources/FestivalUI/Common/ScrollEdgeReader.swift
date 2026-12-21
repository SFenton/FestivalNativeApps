import FestivalCore
import CoreGraphics

// MARK: - Scroll edge tracking

/// Where the scroll-edge fades read the scroll position (`.agents/patterns/scroll-edge.md`,
/// issue #308).
enum ScrollEdgeTracking {
    /// Whether scroll positions come from the platform scroll view
    /// (``PlatformScrollObserver``) because `onScrollGeometryChange` is missing: iOS 17 and
    /// macOS 14, or `FST_DEBUG_LEGACY_SCROLL_GEOMETRY=1` in Debug builds, which exercises
    /// that path on a newer simulator.
    static var usesLegacyPath: Bool {
        if DebugAnimationOverride.legacyScrollGeometry { return true }
        if #available(iOS 18.0, macOS 15.0, *) { return false }
        return true
    }
}

// MARK: - Enclosed scroll view search

/// Picks the scroll view that belongs to some content, from outside it.
enum EnclosedScrollViewSearch {
    /// Smallest share of the content's area a scroll view must cover to be its scroll view.
    static let minimumCoverage: CGFloat = 0.5

    /// The candidate that covers most of `target`, preferring the earliest (outermost) on a
    /// tie, or nil when none covers ``minimumCoverage`` of it.
    ///
    /// - Parameters:
    ///   - target: The content's frame.
    ///   - candidates: Candidate scroll view frames in the same coordinates, outermost
    ///     first.
    /// - Returns: The chosen candidate's index.
    static func best(target: CGRect, candidates: [CGRect]) -> Int? {
        let area = target.width * target.height
        guard area.isFinite, area > 0 else { return nil }
        var best: (index: Int, covered: CGFloat)?
        for (index, frame) in candidates.enumerated() {
            let overlap = frame.intersection(target)
            guard !overlap.isNull else { continue }
            let covered = overlap.width * overlap.height
            guard covered.isFinite, covered >= area * minimumCoverage else { continue }
            if covered > (best?.covered ?? 0) { best = (index, covered) }
        }
        return best?.index
    }
}
