import Foundation

/// UserDefaults keys for the independent Sync and image-art network policies.
public enum ArtworkSettingsKey: String, CaseIterable, Sendable {
    case syncEnabled = "fst.settings.syncEnabled"
    case syncOnCellular = "fst.settings.syncOnCellular"
    case imageArtOnCellular = "fst.settings.imageArtOnCellular"

    /// Read a Boolean while preserving launch arguments in the `NSArgumentDomain`.
    public static func bool(
        _ key: ArtworkSettingsKey, default fallback: Bool,
        in defaults: UserDefaults = .standard
    ) -> Bool {
        defaults.object(forKey: key.rawValue) == nil
            ? fallback : defaults.bool(forKey: key.rawValue)
    }
}

/// One immutable network-policy observation consumed by artwork requests.
public struct ArtworkNetworkPolicy: Sendable, Equatable {
    public var pathKnown = false
    public var pathSatisfied = false
    public var isConstrained = false
    public var isExpensive = false
    public var isLowPower = false
    public var sceneActive = false
    public var syncEnabled = true
    public var syncOnCellular = false
    public var imageArtOnCellular = true

    public init() {}

    /// Whether a scope may use an expensive (cellular or hotspot) network.
    public func allowsExpensive(for scope: ArtworkRequestScope) -> Bool {
        switch scope {
        case .onDemand, .backdrop:
            imageArtOnCellular
        case .bulk:
            syncEnabled && syncOnCellular
        }
    }

    /// Whether a scope permits a constrained (Low Data Mode) request.
    public func allowsConstrained(for scope: ArtworkRequestScope) -> Bool {
        switch scope {
        case .onDemand:
            !isExpensive
        case .backdrop, .bulk:
            false
        }
    }
}

/// Lock-protected artwork network policy, shared by the process when requested.
///
/// The shared instance fails closed until Network.framework delivers a first path.
/// Bare caches use ``open`` so isolated unit tests remain deterministic.
public final class ArtworkNetworkGate: @unchecked Sendable {
    public static let shared = ArtworkNetworkGate()
    public static let generationNotification = Notification.Name(
        "ArtworkNetworkGateGenerationDidChange"
    )

    /// The center on which this gate publishes policy and recovery changes.
    public let notificationCenter: NotificationCenter

    private let lock = NSLock()
    private var policy = ArtworkNetworkPolicy()
    private var currentGeneration = 0
    private var currentRecoveryGeneration = 0
    private var lastRecoveryNotification: Date = .distantPast
    private var continuations: [UUID: AsyncStream<Int>.Continuation] = [:]
    private var pendingLocalCacheUpdate = false
    private var localCacheUpdateTask: Task<Void, Never>?

    /// Create a gate with explicit preference and notification owners.
    ///
    /// - Parameters:
    ///   - open: Whether the initial path is already known and usable.
    ///   - preferences: The suite read at initialization.
    ///   - notificationCenter: The center receiving policy and recovery changes.
    public init(open: Bool, preferences: UserDefaults, notificationCenter: NotificationCenter) {
        self.notificationCenter = notificationCenter
        if open {
            policy.pathKnown = true
            policy.pathSatisfied = true
            policy.sceneActive = true
        }
        syncDefaults(preferences, notify: true)
    }

    /// Create a gate using the standard preferences and the process default center.
    /// - Parameter open: Whether the initial path is already known and usable.
    public convenience init(open: Bool = false) {
        self.init(open: open, preferences: .standard, notificationCenter: NotificationCenter.default)
    }

    /// An already-known open gate for isolated cache tests.
    public static func open() -> ArtworkNetworkGate {
        ArtworkNetworkGate(open: true)
    }

    /// Create an already-known open gate with explicit preference and notification owners.
    ///
    /// - Parameters:
    ///   - preferences: The suite read at initialization.
    ///   - notificationCenter: The center receiving policy and recovery changes.
    /// - Returns: An open gate whose notifications stay on the supplied center.
    public static func open(
        preferences: UserDefaults, notificationCenter: NotificationCenter
    ) -> ArtworkNetworkGate {
        ArtworkNetworkGate(open: true, preferences: preferences, notificationCenter: notificationCenter)
    }

    /// Monotonic policy generation observed by tiles and backgrounds.
    public var generation: Int {
        lock.withLock { currentGeneration }
    }

    /// Recovery-only generation used to resume failed artwork without foreground restarts.
    public var recoveryGeneration: Int {
        lock.withLock { currentRecoveryGeneration }
    }

    /// Current policy snapshot.
    public var snapshot: ArtworkNetworkPolicy {
        lock.withLock { policy }
    }

    /// Whether visible on-demand artwork may use the network.
    public var allowsOnDemand: Bool {
        let value = snapshot
        return value.pathSatisfied
            && (!value.isExpensive || (value.imageArtOnCellular && !value.isConstrained))
    }

    /// Whether decorative backdrop artwork may use the network.
    public var allowsBackdrop: Bool {
        let value = snapshot
        return value.pathSatisfied && !value.isConstrained
            && (!value.isExpensive || value.imageArtOnCellular)
    }

    /// Whether foreground bulk synchronization may use the network.
    public var allowsBulk: Bool {
        let value = snapshot
        return value.pathSatisfied && !value.isConstrained
            && (!value.isExpensive || value.syncOnCellular)
            && !value.isLowPower && value.sceneActive && value.syncEnabled
    }

    /// Whether successful network artwork is written to the user-controlled store.
    public var persistsFetches: Bool { snapshot.syncEnabled }

    /// Request flag for an expensive path, scoped independently from visible UI traffic.
    public func allowsExpensive(for scope: ArtworkRequestScope) -> Bool {
        snapshot.allowsExpensive(for: scope)
    }

    /// Request flag for a Low Data path, scoped independently from bulk traffic.
    public func allowsConstrained(for scope: ArtworkRequestScope) -> Bool {
        snapshot.allowsConstrained(for: scope)
    }

    /// Listen for every monotonic policy change.
    public func generations() -> AsyncStream<Int> {
        let identifier = UUID()
        return AsyncStream { continuation in
            lock.lock()
            let current = currentGeneration
            continuations[identifier] = continuation
            lock.unlock()
            continuation.yield(current)
            continuation.onTermination = { [weak self] _ in
                self?.removeContinuation(identifier)
            }
        }
    }

    /// Update the Network.framework path and energy/scene state.
    ///
    /// - Parameters:
    ///   - pathKnown: Whether a first path was delivered.
    ///   - pathSatisfied: Whether the path can send traffic.
    ///   - constrained: Low Data Mode.
    ///   - expensive: Cellular or another metered interface.
    ///   - lowPower: Process Low Power Mode.
    ///   - sceneActive: Whether the app is foreground-active.
    public func update(
        pathKnown: Bool, pathSatisfied: Bool, constrained: Bool,
        expensive: Bool, lowPower: Bool, sceneActive: Bool,
        notify: Bool = true
    ) {
        updatePolicy({ value in
            value.pathKnown = pathKnown
            value.pathSatisfied = pathSatisfied
            value.isConstrained = constrained
            value.isExpensive = expensive
            value.isLowPower = lowPower
            value.sceneActive = sceneActive
        }, notify: notify)
    }

    /// Update the monitor-owned path fields without replacing the current scene state.
    ///
    /// A Network.framework callback can use this method on its monitor queue with
    /// `notify` set to false; the UI actor then publishes the observable mirror.
    public func updatePath(
        known: Bool, satisfied: Bool, constrained: Bool,
        expensive: Bool, lowPower: Bool, notify: Bool = true
    ) {
        updatePolicy({ value in
            value.pathKnown = known
            value.pathSatisfied = satisfied
            value.isConstrained = constrained
            value.isExpensive = expensive
            value.isLowPower = lowPower
        }, notify: notify)
    }

    /// Update the main-actor scene and energy fields without touching monitor-owned path state.
    public func updateSceneAndPower(
        lowPower: Bool, sceneActive: Bool, notify: Bool = true
    ) {
        updatePolicy({ value in
            value.isLowPower = lowPower
            value.sceneActive = sceneActive
        }, notify: notify)
    }

    /// Publish a path change after the main-actor observable mirror has updated.
    @MainActor
    public func postGenerationChange() {
        notificationCenter.post(
            name: Self.generationNotification, object: self
        )
    }

    /// Re-read every user-controlled artwork network preference.
    public func syncDefaults(
        _ defaults: UserDefaults = .standard, notify: Bool = true
    ) {
        updatePolicy({ value in
            value.syncEnabled = ArtworkSettingsKey.bool(
                .syncEnabled, default: true, in: defaults
            )
            value.syncOnCellular = ArtworkSettingsKey.bool(
                .syncOnCellular, default: false, in: defaults
            )
            value.imageArtOnCellular = ArtworkSettingsKey.bool(
                .imageArtOnCellular, default: true, in: defaults
            )
        }, notify: notify)
    }

    /// Resume failed artwork at most once per five-second recovery window.
    public func notifyConnectivityRecovered(now: Date = .now) {
        guard bumpRecovery(
            onlyIf: { now.timeIntervalSince(lastRecoveryNotification) >= 5 },
            now: now
        ) else { return }
        notificationCenter.post(
            name: Self.generationNotification, object: self
        )
    }

    /// Resume paused artwork after a bulk write fills the local store.
    public func notifyLocalCacheUpdated() {
        lock.lock()
        pendingLocalCacheUpdate = true
        guard localCacheUpdateTask == nil else {
            lock.unlock()
            return
        }
        localCacheUpdateTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            self?.flushLocalCacheUpdates()
        }
        lock.unlock()
    }

    /// Publish one pending local-cache recovery and cancel its trailing wait.
    public func flushLocalCacheUpdates() {
        lock.lock()
        let shouldNotify = pendingLocalCacheUpdate
        pendingLocalCacheUpdate = false
        localCacheUpdateTask?.cancel()
        localCacheUpdateTask = nil
        if shouldNotify { currentRecoveryGeneration += 1 }
        lock.unlock()
        guard shouldNotify else { return }
        notificationCenter.post(
            name: Self.generationNotification, object: self
        )
    }

    /// Wait for one initial path delivery, then fail closed if no usable path arrives.
    public func waitForInitialPath(timeout: Duration = .milliseconds(500)) async -> Bool {
        if snapshot.pathKnown { return allowsOnDemand }
        let stream = generations()
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask { [weak self] in
                for await _ in stream {
                    guard let self else { return false }
                    if self.snapshot.pathKnown {
                        return self.allowsOnDemand
                    }
                }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let result = await group.next() ?? false
            group.cancelAll()
            return result
        }
    }

    private func updatePolicy(
        _ change: (inout ArtworkNetworkPolicy) -> Void, notify: Bool = true
    ) {
        var generation = 0
        var listeners: [AsyncStream<Int>.Continuation] = []
        var changed = false
        lock.lock()
        var next = policy
        change(&next)
        if next != policy {
            policy = next
            currentGeneration += 1
            generation = currentGeneration
            listeners = Array(continuations.values)
            changed = true
        }
        lock.unlock()
        guard changed else { return }
        listeners.forEach { $0.yield(generation) }
        if notify {
            notificationCenter.post(
                name: Self.generationNotification, object: self
            )
        }
    }

    private func removeContinuation(_ identifier: UUID) {
        lock.withLock { continuations[identifier] = nil }
    }

    private func bumpRecovery(
        onlyIf allowed: () -> Bool, now: Date?
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard allowed() else { return false }
        if let now { lastRecoveryNotification = now }
        currentRecoveryGeneration += 1
        return true
    }
}
