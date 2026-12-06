import Foundation

/// Vertical travel direction used to choose the next artwork window.
enum SongsArtworkDirection: Equatable {
    case forward
    case backward

    /// Resolve motion from the change in collection content offset.
    ///
    /// - Parameters:
    ///   - previous: Last observed content offset.
    ///   - current: New content offset.
    /// - Returns: A direction for changed offsets, or nil while stationary.
    static func changed(from previous: CGFloat, to current: CGFloat) -> Self? {
        let delta = current - previous
        guard abs(delta) >= 0.5 else { return nil }
        return delta > 0 ? .forward : .backward
    }
}

/// One Songs snapshot's artwork order and direct `IndexPath` lookup.
struct SongsArtworkLookaheadIndex {
    /// A song row in the live snapshot.
    struct Entry {
        let indexPath: IndexPath
        let artwork: String?
    }

    private let artwork: [String?]
    private let positions: [IndexPath: Int]

    /// Build the cheap array/dictionary pair once per snapshot.
    ///
    /// - Parameter entries: Song rows in collection-view traversal order.
    init(entries: [Entry]) {
        artwork = entries.map(\.artwork)
        positions = Dictionary(
            uniqueKeysWithValues: entries.enumerated().map { ($0.element.indexPath, $0.offset) }
        )
    }

    /// Number of song items represented by this snapshot.
    var count: Int { artwork.count }

    /// Resolve a displayed row without consulting the diffable snapshot.
    ///
    /// - Parameter indexPath: The collection row about to appear.
    /// - Returns: Its zero-based position in the flattened song array.
    func position(for indexPath: IndexPath) -> Int? {
        positions[indexPath]
    }

    /// Read one row's cover without a snapshot walk.
    ///
    /// - Parameter position: Flattened song position.
    /// - Returns: The row's public artwork path, if present.
    func artwork(at position: Int) -> String? {
        guard artwork.indices.contains(position) else { return nil }
        return artwork[position]
    }
}

/// The work that moves with one `willDisplay` window.
struct SongsArtworkLookaheadPlan: Equatable {
    /// Flattened positions whose handles should remain/start.
    let desired: [Int]
    /// Existing handles that left the current directional window.
    let cancel: [Int]

    /// Cancel every active position when the list snapshot is replaced.
    ///
    /// - Parameter active: Existing prefetch handles.
    /// - Returns: A reset plan with no speculative work.
    static func snapshotChange(active: Set<Int>) -> Self {
        Self(desired: [], cancel: active.sorted())
    }

    /// Plan two visible-item windows without walking the diffable snapshot.
    ///
    /// - Parameters:
    ///   - anchor: Newly displayed flattened song position.
    ///   - visibleItemCount: Current visible song-row count, not a device heuristic.
    ///   - direction: Scroll direction for the next rows.
    ///   - itemCount: Number of song rows in the flat snapshot.
    ///   - active: Flattened positions whose prefetch handles exist.
    ///   - policy: Shared resource/visibility decision for speculative artwork.
    /// - Returns: Desired and obsolete positions. A blocked policy cancels every handle.
    static func make(
        anchor: Int, visibleItemCount: Int, direction: SongsArtworkDirection,
        itemCount: Int, active: Set<Int>, policy: ArtworkPlaybackPolicy
    ) -> Self {
        guard policy.mayLoad else {
            return Self(desired: [], cancel: active.sorted())
        }
        let count = max(1, visibleItemCount) * 2
        let desired: [Int]
        switch direction {
        case .forward:
            desired = (1...count).map { anchor + $0 }.filter { (0..<itemCount).contains($0) }
        case .backward:
            desired = (1...count).map { anchor - $0 }.filter { (0..<itemCount).contains($0) }
        }
        let window = Set(desired)
        return Self(desired: desired, cancel: active.filter { !window.contains($0) }.sorted())
    }
}
