import CoreGraphics

/// Resolves which notification rows count as observed in the open sheet.
enum NotificationSeenVisibility {
    /// Minimum fraction of a row that must be visible to count as observed.
    static let threshold: CGFloat = 0.9

    /// Visible row height divided by the shorter of its row or viewport height.
    ///
    /// - Parameters:
    ///   - row: The row frame in the collection's content coordinate space.
    ///   - viewport: The visible list viewport.
    /// - Returns: A clamped visible fraction, or zero when either measured height is empty.
    static func visibleRatio(row: CGRect, viewport: CGRect) -> CGFloat {
        let denominator = min(row.height, viewport.height)
        guard denominator > 0 else { return 0 }
        let intersection = row.intersection(viewport)
        guard !intersection.isNull, !intersection.isEmpty else { return 0 }
        return min(max(intersection.height / denominator, 0), 1)
    }

    /// Notification IDs whose visible rows reach ``threshold`` and remain candidates.
    ///
    /// - Parameters:
    ///   - rows: Current row IDs and frames in collection-content coordinates.
    ///   - viewport: The visible list viewport.
    ///   - candidates: Unread IDs not already reported during this open.
    /// - Returns: Candidate IDs observed at or above ``threshold``.
    static func observed(
        rows: [(id: String, frame: CGRect)], viewport: CGRect, candidates: Set<String>
    ) -> Set<String> {
        Set(rows.compactMap { row in
            guard candidates.contains(row.id),
                  visibleRatio(row: row.frame, viewport: viewport) >= threshold else {
                return nil
            }
            return row.id
        })
    }
}
