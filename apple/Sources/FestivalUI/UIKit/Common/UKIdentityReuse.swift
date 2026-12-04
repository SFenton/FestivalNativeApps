import Foundation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Identity reuse pool

/// A deterministic, bounded set of collection-view reuse identifiers keyed by item identity.
///
/// The first `capacity - 1` identities receive dedicated identifiers. Every later identity
/// deterministically shares the final identifier, matching the accepted P4 Notifications behavior.
struct UKIdentityReusePool<Identity: Hashable> {
    /// The accepted P4 cap.
    static var defaultCapacity: Int { 60 }

    /// Number of registered reuse identifiers.
    let capacity: Int
    /// Every identifier UIKit must register before the pool can be used.
    let allIdentifiers: [String]

    private let dedicatedCapacity: Int
    private let overflowIdentifier: String
    private var identifiersByIdentity: [Identity: String] = [:]

    /// Creates a reusable pool.
    ///
    /// - Parameters:
    ///   - identifierPrefix: Stable prefix for the generated identifiers.
    ///   - capacity: Total dedicated-plus-overflow identifier count.
    init(identifierPrefix: String, capacity: Int = Self.defaultCapacity) {
        precondition(!identifierPrefix.isEmpty)
        precondition(capacity > 0)
        self.capacity = capacity
        dedicatedCapacity = capacity - 1
        allIdentifiers = (0..<capacity).map { "\(identifierPrefix).\($0)" }
        overflowIdentifier = allIdentifiers[capacity - 1]
    }

    /// Returns the stable identifier assigned to an identity.
    ///
    /// - Parameter identity: Item identity.
    /// - Returns: One registered identifier. Identities beyond the dedicated slots share
    ///   the final overflow identifier for the pool's lifetime.
    mutating func identifier(for identity: Identity) -> String {
        if let identifier = identifiersByIdentity[identity] { return identifier }
        guard identifiersByIdentity.count < dedicatedCapacity else {
            return overflowIdentifier
        }
        let identifier = allIdentifiers[identifiersByIdentity.count]
        identifiersByIdentity[identity] = identifier
        return identifier
    }

    /// Clears identity affinity while retaining the registered identifier set.
    mutating func reset() {
        identifiersByIdentity.removeAll(keepingCapacity: true)
    }
}

// MARK: - Binding keys

/// A reusable view that remembers the rendered inputs from its most recent binding.
@MainActor
protocol UKBindingKeyed: AnyObject {
    associatedtype UKBindingKey: Equatable

    /// The last fully rendered key. `nil` means the hierarchy has not been built.
    var ukLastBindingKey: UKBindingKey? { get set }
}

@MainActor
extension UKBindingKeyed {
    /// Records a key and reports whether the view must perform a full render.
    ///
    /// - Parameter key: Every input that affects the rendered hierarchy or text.
    /// - Returns: `true` on the first binding or whenever a rendered input changes.
    @discardableResult
    func ukBindingDidChange(_ key: UKBindingKey) -> Bool {
        guard ukLastBindingKey != key else { return false }
        ukLastBindingKey = key
        return true
    }
}

/// Traits that affect native UIKit text, colour, layout and image measurement.
#if canImport(UIKit)
struct UKRenderedTraitInputs: Equatable {
    let preferredContentSizeCategory: UIContentSizeCategory
    let legibilityWeight: UILegibilityWeight
    let accessibilityContrast: UIAccessibilityContrast
    let userInterfaceStyle: UIUserInterfaceStyle
    let userInterfaceLayoutDirection: UITraitEnvironmentLayoutDirection
    let horizontalSizeClass: UIUserInterfaceSizeClass
    let verticalSizeClass: UIUserInterfaceSizeClass
    let displayScale: CGFloat

    /// Captures the rendered portion of a UIKit trait collection.
    ///
    /// - Parameter traits: The traits used to lay out the binding.
    init(_ traits: UITraitCollection) {
        preferredContentSizeCategory = traits.preferredContentSizeCategory
        legibilityWeight = traits.legibilityWeight
        accessibilityContrast = traits.accessibilityContrast
        userInterfaceStyle = traits.userInterfaceStyle
        userInterfaceLayoutDirection = traits.layoutDirection
        horizontalSizeClass = traits.horizontalSizeClass
        verticalSizeClass = traits.verticalSizeClass
        displayScale = traits.displayScale
    }
}
#endif

// MARK: - Identity value cache

/// A small least-recently-used policy for identity-owned values.
///
/// Callers decide how to release evicted values. Pinned identities are never selected
/// as eviction victims while an unprotected entry exists.
struct UKIdentityLRU<Identity: Hashable, Value> {
    private struct Entry {
        let identity: Identity
        let value: Value
    }

    /// Maximum number of cached values.
    let capacity: Int
    private var entries: [Entry] = []

    /// Creates an LRU with a positive cap.
    ///
    /// - Parameter capacity: Maximum retained identities.
    init(capacity: Int) {
        precondition(capacity > 0)
        self.capacity = capacity
    }

    /// Number of retained identities.
    var count: Int { entries.count }

    /// Cached identities in recency order, least recent first.
    var identities: Set<Identity> { Set(entries.map(\.identity)) }

    /// Returns a value and marks its identity as most recently used.
    ///
    /// - Parameter identity: Identity to look up.
    /// - Returns: The cached value, or `nil` after eviction.
    mutating func value(for identity: Identity) -> Value? {
        guard let index = entries.firstIndex(where: { $0.identity == identity }) else { return nil }
        let entry = entries.remove(at: index)
        entries.append(entry)
        return entry.value
    }

    /// Inserts or replaces a value, evicting the least-recently-used unprotected identity.
    ///
    /// - Parameters:
    ///   - value: Value owned by the identity.
    ///   - identity: Stable item identity.
    ///   - protected: Visible or near-visible identities that must be retained.
    /// - Returns: Values released by the cap, in eviction order.
    @discardableResult
    mutating func set(
        _ value: Value, for identity: Identity, protected: Set<Identity> = []
    ) -> [Value] {
        if let index = entries.firstIndex(where: { $0.identity == identity }) {
            entries.remove(at: index)
        }
        entries.append(Entry(identity: identity, value: value))
        var evicted: [Value] = []
        while entries.count > capacity {
            guard let index = entries.firstIndex(where: { !protected.contains($0.identity) }) else {
                let refused = entries.removeLast()
                evicted.append(refused.value)
                break
            }
            evicted.append(entries.remove(at: index).value)
        }
        return evicted
    }

    /// Removes cached values except for the supplied identities.
    ///
    /// - Parameter protected: Identities to retain.
    /// - Returns: Values released by the purge, in previous recency order.
    @discardableResult
    mutating func removeAll(except protected: Set<Identity>) -> [Value] {
        var retained: [Entry] = []
        var removed: [Value] = []
        for entry in entries {
            if protected.contains(entry.identity) {
                retained.append(entry)
            } else {
                removed.append(entry.value)
            }
        }
        entries = retained
        return removed
    }

    /// Removes every retained value.
    mutating func removeAll() {
        entries.removeAll(keepingCapacity: true)
    }
}

// MARK: - Fitted height cache

/// A bounded least-recently-used cache for exact self-sized collection heights.
struct UKFittedHeightCache<Key: Equatable> {
    private struct Entry {
        let key: Key
        let height: CGFloat
    }

    private let capacity: Int
    private var entries: [Entry] = []

    /// Creates a fitted-height cache.
    ///
    /// - Parameter capacity: Maximum keys retained.
    init(capacity: Int = 8) {
        precondition(capacity > 0)
        self.capacity = capacity
    }

    /// Returns a cached height and marks it as most recently used.
    ///
    /// - Parameter key: Complete rendered binding and width inputs.
    /// - Returns: The previously fitted height, if present.
    mutating func value(for key: Key) -> CGFloat? {
        guard let index = entries.firstIndex(where: { $0.key == key }) else { return nil }
        let entry = entries.remove(at: index)
        entries.append(entry)
        return entry.height
    }

    /// Stores a fitted height, retaining at most the configured capacity.
    ///
    /// - Parameters:
    ///   - height: Exact fitted height.
    ///   - key: Complete rendered binding and width inputs.
    mutating func set(_ height: CGFloat, for key: Key) {
        if let index = entries.firstIndex(where: { $0.key == key }) {
            entries.remove(at: index)
        }
        entries.append(Entry(key: key, height: height))
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
    }

    /// Invalidates all measured heights.
    mutating func removeAll() {
        entries.removeAll(keepingCapacity: true)
    }
}
