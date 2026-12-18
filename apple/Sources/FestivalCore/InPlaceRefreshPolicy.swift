import Foundation

// MARK: - In-place refresh

/// Why rendered content is being refreshed.
public enum InPlaceRefreshReason: Equatable, Sendable {
    case initialLoad, backgroundSync, pullToRefresh, userIntentChange
}

/// Native motion and loading decisions shared by SwiftUI and UIKit.
public struct InPlaceRefreshMotion: Equatable, Sendable {
    public let animatesDifferences: Bool
    public let crossfadeDuration: TimeInterval
    public let layoutDuration: TimeInterval
    public let preservesScrollAnchor: Bool
    public let showsFullPageLoadingGate: Bool
    public let suppressesEntranceStagger: Bool

    /// Resolves motion without hiding a retained list or changing its reader's anchor.
    public static func resolve(
        reason: InPlaceRefreshReason, hasLoadedContent: Bool, reduceMotion: Bool,
        stillBackground: Bool, keepFades: Bool, fadeInEnabled: Bool
    ) -> Self {
        let animated = !reduceMotion && !(stillBackground && !keepFades) && fadeInEnabled
        let preserves = reason == .backgroundSync || reason == .pullToRefresh
        return Self(
            animatesDifferences: animated,
            crossfadeDuration: animated ? 0.20 : 0,
            layoutDuration: animated ? 0.28 : 0,
            preservesScrollAnchor: preserves,
            showsFullPageLoadingGate: !hasLoadedContent && reason == .initialLoad,
            suppressesEntranceStagger: preserves
        )
    }
}

/// The strongly typed native motion outcome when a reader is interacting.
public enum UKInPlaceRefreshMotionResult: Equatable, Sendable {
    case deferred
    case instant(InPlaceRefreshMotion)
    case animated(InPlaceRefreshMotion)
}

/// A pure structural diff on logical IDs, independent of block or cell identities.
public struct InPlaceDiffPlan<ID: Hashable & Sendable>: Equatable, Sendable {
    public let animatesStructure: Bool
    public let survivingAnchor: ID?
    public let reconfigured: Set<ID>

    /// Plans surviving rows and the nearest fallback when the leading row is removed.
    public init(
        old: [ID], new: [ID], visible: [ID], anchor: ID?,
        reconfigured: Set<ID>, animationThreshold: Int = 40
    ) {
        let oldSet = Set(old), newSet = Set(new)
        let oldPositions = Dictionary(old.enumerated().map { ($0.element, $0.offset) },
                                      uniquingKeysWith: { first, _ in first })
        let newPositions = Dictionary(new.enumerated().map { ($0.element, $0.offset) },
                                      uniquingKeysWith: { first, _ in first })
        let surviving = old.filter { newSet.contains($0) }
        let survivingNew = new.filter { oldSet.contains($0) }
        var edits = Set(oldSet.symmetricDifference(newSet))
        for (index, id) in surviving.enumerated() where survivingNew[index] != id {
            edits.insert(id)
            edits.insert(survivingNew[index])
        }
        let oldAnchorIndex = anchor.flatMap { oldPositions[$0] }
        let above = edits.contains { id in
            guard let oldAnchorIndex else { return false }
            let oldIndex = oldPositions[id]
            let newIndex = newPositions[id]
            if let oldIndex, let newIndex {
                return oldIndex < oldAnchorIndex || newIndex < (anchor.flatMap { newPositions[$0] } ?? oldAnchorIndex)
            }
            if let oldIndex { return oldIndex < oldAnchorIndex }
            if let newIndex { return newIndex < oldAnchorIndex }
            return false
        }
        animatesStructure = !above && edits.count <= animationThreshold
        if let anchor, newSet.contains(anchor) {
            survivingAnchor = anchor
        } else if let visible = visible.first(where: { newSet.contains($0) }) {
            survivingAnchor = visible
        } else if let index = oldAnchorIndex {
            let after = old.dropFirst(index + 1).first { newSet.contains($0) }
            let before = old.prefix(index).reversed().first { newSet.contains($0) }
            if let after, let before {
                let afterDistance = (oldPositions[after] ?? 0) - index
                let beforeDistance = index - (oldPositions[before] ?? 0)
                survivingAnchor = afterDistance <= beforeDistance ? after : before
            } else {
                survivingAnchor = after ?? before
            }
        } else {
            survivingAnchor = nil
        }
        self.reconfigured = reconfigured.intersection(newSet)
    }

    /// Restores a captured anchor while respecting the scroller's current bounds.
    public static func clampedTargetOffset(
        capturedViewportY: Double, currentViewportY: Double, currentOffset: Double,
        minOffset: Double, maxOffset: Double, wasAtTop: Bool
    ) -> Double {
        guard !wasAtTop else { return minOffset }
        return min(maxOffset, max(minOffset, currentOffset + currentViewportY - capturedViewportY))
    }

    /// Restores a captured anchor while respecting the scroller's current bounds.
    public func clampedTargetOffset(
        capturedViewportY: Double, currentViewportY: Double, currentOffset: Double,
        minOffset: Double, maxOffset: Double, wasAtTop: Bool
    ) -> Double {
        Self.clampedTargetOffset(capturedViewportY: capturedViewportY, currentViewportY: currentViewportY,
                                 currentOffset: currentOffset, minOffset: minOffset, maxOffset: maxOffset,
                                 wasAtTop: wasAtTop)
    }
}
