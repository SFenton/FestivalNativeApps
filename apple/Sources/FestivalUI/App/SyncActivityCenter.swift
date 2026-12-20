import Foundation
import Observation
import OSLog
import FestivalCore
#if os(macOS)
import AppKit
#endif

@MainActor
protocol SyncConnectivitySource: AnyObject {
    var state: SyncConnectivityState { get }
}

@MainActor
protocol SyncDomainEngine: AnyObject {
    var domain: SyncDomainID { get }
    var activity: SyncDomainActivity { get }
    var lastCompleted: Date? { get }
    var isColdOrBulk: Bool { get }
    var isRunning: Bool { get }
    func syncNow()
    func syncIfNotBackedOff()
    func cancelForClear()
    func clear() async -> SyncClearResult
    func clear(_ domain: SyncDomainID) async -> SyncClearResult
}

extension SyncDomainEngine {
    var isColdOrBulk: Bool { false }
    var isRunning: Bool { false }
    func syncIfNotBackedOff() { syncNow() }
    func clear(_ domain: SyncDomainID) async -> SyncClearResult { await clear() }
}

@MainActor
private final class ArtworkConnectivitySource: SyncConnectivitySource {
    var state: SyncConnectivityState {
        let status = ArtworkNetworkStatus.shared
        return !status.pathKnown ? .unknown : status.pathSatisfied ? .online : .offline
    }
}

/// Snapshot of instrument-pruning settings used to debounce changes before disk IO.
@MainActor
private struct SyncInstrumentSnapshot: Equatable {
    let visible: Set<Instrument>
    let onlySelected: Bool
    let enabled: Bool

    static func current() -> Self {
        Self(
            visible: FestivalLaunchResets.visibleInstruments(),
            onlySelected: SyncDomainSettings.selectedInstrumentsOnly.value(),
            enabled: SyncDomainSettings.topSongLeaderboards.value()
        )
    }
}

/// The window's single activity publication and domain registration owner.
@MainActor
@Observable
final class SyncActivityCenter {
    static let defaultInstrumentDebounce: Duration = .milliseconds(500)
    private static let log = Logger(subsystem: "com.sfenton.festivalscoretracker", category: "sync-activity")
    @ObservationIgnored private let connectivitySource: any SyncConnectivitySource
    @ObservationIgnored private let instrumentDebounce: Duration
    @ObservationIgnored private var engines: [SyncDomainID: any SyncDomainEngine] = [:]
    @ObservationIgnored private var tracking = Set<SyncDomainID>()
    @ObservationIgnored private var registrations: [SyncDomainID: UUID] = [:]
    @ObservationIgnored nonisolated(unsafe) private var observer: NSObjectProtocol?
    @ObservationIgnored private var instrumentsTask: Task<Void, Never>?
    @ObservationIgnored private var instrumentProbeTask: Task<Set<Instrument>, Never>?
    @ObservationIgnored private var instrumentProbe: @MainActor () async -> Set<Instrument>
    @ObservationIgnored private var instrumentClear: @MainActor (Set<Instrument>) async throws -> Void
    @ObservationIgnored private var instrumentTrashSweep: @MainActor () throws -> Void
    @ObservationIgnored private var instrumentStorage: @MainActor () async -> Void
    @ObservationIgnored private var disabledDomainReconciler: (@MainActor () async -> Void)?
    @ObservationIgnored private var appliedInstruments: SyncInstrumentSnapshot
    @ObservationIgnored private var pendingInstruments: SyncInstrumentSnapshot
    @ObservationIgnored private var needsInstrumentPruneRetry = false
    @ObservationIgnored private var structuredDomainEnabled: [SyncDomainID: Bool] = [:]
    @ObservationIgnored private var lastSyncedInstruments = Set<Instrument>()
    @ObservationIgnored private var runDomains = Set<SyncDomainID>()
    @ObservationIgnored private var lastRunWasActive = false
    @ObservationIgnored private var manualDomains = Set<SyncDomainID>()
    @ObservationIgnored private var pendingReconnectDomains = Set<SyncDomainID>()
    @ObservationIgnored private var clearingDepth: [SyncDomainID: Int] = [:]
    @ObservationIgnored private var indicatorTask: Task<Void, Never>?
    @ObservationIgnored private var indicatorState = SyncActivityIndicatorTransition.hidden
    private var sceneBackgrounded = false
    @ObservationIgnored nonisolated(unsafe) private var lifecycleObservers: [NSObjectProtocol] = []
    private(set) var indicatorVisible = false
    private(set) var indicatorHidesImmediately = true
    private(set) var connectivity: SyncConnectivityState = .unknown
    private(set) var progress = OverallSyncProgress()
    private(set) var hasSyncedHiddenInstruments = false
    private(set) var isManualSyncInFlight = false
    private(set) var lastRunWasManual = false
    private(set) var manualCompletionCount = 0
    private(set) var instrumentClearError: String?
    var registeredDomains: Set<SyncDomainID> { Set(engines.keys) }
    var isBusy: Bool { !progress.activeDomains.isEmpty }
    var indicatorMode: SyncHeaderIndicatorMode {
        if sceneBackgrounded { return .hidden }
        if connectivity == .offline { return .offline }
        return indicatorVisible ? .syncing : .hidden
    }
    var headerAccessibilityLabel: String {
        switch indicatorMode {
        case .offline: "Offline"
        case .syncing: isBusy ? "Syncing offline data" : "Syncing"
        case .hidden: "Syncing"
        }
    }
    var isSceneBackgrounded: Bool { sceneBackgrounded }

    init(connectivity: (any SyncConnectivitySource)? = nil,
         instrumentProbe: @escaping @MainActor () async -> Set<Instrument> = { [] },
         instrumentClear: @escaping @MainActor (Set<Instrument>) async throws -> Void = { _ in },
         instrumentTrashSweep: @escaping @MainActor () throws -> Void = {},
         instrumentStorage: @escaping @MainActor () async -> Void = {},
         instrumentDebounce: Duration = SyncActivityCenter.defaultInstrumentDebounce) {
        connectivitySource = connectivity ?? ArtworkConnectivitySource()
        self.instrumentDebounce = instrumentDebounce
        self.instrumentProbe = instrumentProbe
        self.instrumentClear = instrumentClear
        self.instrumentTrashSweep = instrumentTrashSweep
        self.instrumentStorage = instrumentStorage
        let initial = SyncInstrumentSnapshot.current()
        self.appliedInstruments = initial
        self.pendingInstruments = initial
        self.connectivity = connectivitySource.state
        for domain in SyncDomainID.allCases where domain != .songs && domain != .albumArt {
            structuredDomainEnabled[domain] = SyncDomainSettings.setting(for: domain)?.value() == true
        }
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.settingsChanged() } }
        #if os(macOS)
        for name in [NSApplication.didResignActiveNotification, NSApplication.didBecomeActiveNotification] {
            let resigned = name == NSApplication.didResignActiveNotification
            lifecycleObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.sceneBackgrounded(resigned)
                }
            })
        }
        #endif
        observeConnectivity()
        instrumentsChanged()
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        lifecycleObservers.forEach(NotificationCenter.default.removeObserver)
        instrumentsTask?.cancel()
        instrumentProbeTask?.cancel()
        indicatorTask?.cancel()
    }

    func register(_ engine: any SyncDomainEngine) {
        engines[engine.domain] = engine
        tracking.remove(engine.domain)
        registrations[engine.domain] = UUID()
        observe(engine)
        flushPendingReconnectDomains()
        if engine.domain != .songs, engine.domain != .albumArt,
           SyncDomainSettings.setting(for: engine.domain)?.value() == false,
           let reconciler = disabledDomainReconciler {
            Task { @MainActor in await reconciler() }
        }
        refresh()
    }

    /// Block automatic and manual re-sync for `domains` while an async clear is in flight.
    func beginClearing(_ domains: Set<SyncDomainID>) {
        for domain in domains {
            clearingDepth[domain, default: 0] += 1
            manualDomains.remove(domain)
        }
    }

    /// Release clearing guards for `domains` and run any deferred re-syncs once idle.
    func finishClearing(_ domains: Set<SyncDomainID>) {
        for domain in domains {
            let next = (clearingDepth[domain] ?? 0) - 1
            if next > 0 { clearingDepth[domain] = next } else { clearingDepth.removeValue(forKey: domain) }
        }
        flushPendingReconnectDomains()
    }

    private func isClearing(_ domain: SyncDomainID) -> Bool {
        (clearingDepth[domain] ?? 0) > 0
    }

    /// Run a structured domain engine now when online and idle, or queue it for after clear, reconnect or registration.
    func scheduleResyncWhenOnline(_ domain: SyncDomainID) {
        guard domain != .songs, domain != .albumArt else { return }
        guard SyncDomainSettings.setting(for: domain)?.value() == true else {
            pendingReconnectDomains.remove(domain)
            return
        }
        if !isClearing(domain), connectivity == .online, let engine = engines[domain] {
            pendingReconnectDomains.remove(domain)
            engine.syncIfNotBackedOff()
        } else {
            pendingReconnectDomains.insert(domain)
        }
    }

    func syncNow() {
        guard connectivity != .offline, !isManualSyncInFlight else { return }
        if needsInstrumentPruneRetry {
            Task { @MainActor in _ = await self.applyInstrumentPolicy(resync: false) }
        }
        if let reconciler = disabledDomainReconciler {
            Task { @MainActor in await reconciler() }
        }
        isManualSyncInFlight = true
        lastRunWasManual = true
        manualDomains = []
        runDomains.removeAll()
        progress = .init()
        for (domain, engine) in engines where domain == .songs || SyncDomainSettings.setting(for: domain)?.value() == true {
            if isClearing(domain) {
                pendingReconnectDomains.insert(domain)
                continue
            }
            pendingReconnectDomains.remove(domain)
            manualDomains.insert(domain)
            engine.syncNow()
        }
        refresh()
        if manualDomains.isEmpty { isManualSyncInFlight = false }
    }

    func engine(_ domain: SyncDomainID) -> (any SyncDomainEngine)? { engines[domain] }

    func setInstrumentStorage(_ update: @escaping @MainActor () async -> Void) { instrumentStorage = update }

    func setDisabledDomainReconciler(_ reconciler: @escaping @MainActor () async -> Void) {
        disabledDomainReconciler = reconciler
    }

    func clear(_ domain: SyncDomainID) async -> SyncClearResult {
        beginClearing([domain])
        defer { finishClearing([domain]) }
        guard let engine = engines[domain] else { return .cleared }
        engine.cancelForClear()
        updateIndicator(force: true)
        return await engine.clear()
    }

    func clearOffline() async -> Bool {
        let results = await clearOfflineDomains()
        return results.values.allSatisfy { $0 == .cleared }
    }

    /// Cancel the five structured facades without running redundant SQLite clears.
    func cancelOfflineForRootClear() {
        for domain in SyncDomainID.allCases where domain != .songs && domain != .albumArt {
            engines[domain]?.cancelForClear()
        }
        isManualSyncInFlight = false
        manualDomains.removeAll()
        lastRunWasManual = false
        updateIndicator(force: true)
    }

    /// Return each engine's result so Clear All can retain failed domains independently.
    func clearOfflineDomains() async -> [SyncDomainID: SyncClearResult] {
        let structuredDomains = Set(SyncDomainID.allCases.filter { $0 != .songs && $0 != .albumArt })
        beginClearing(structuredDomains)
        defer { finishClearing(structuredDomains) }
        isManualSyncInFlight = false
        manualDomains.removeAll()
        lastRunWasManual = false
        updateIndicator(force: true)
        var results: [SyncDomainID: SyncClearResult] = [:]
        for domain in SyncDomainID.allCases where domain != .songs && domain != .albumArt {
            if let engine = engines[domain] {
                engine.cancelForClear()
                let result = await engine.clear()
                results[domain] = result
                switch result {
                case .cleared: break
                case .busy:
                    Self.log.error("Couldn’t clear \(domain.rawValue): sync is busy")
                case let .failed(message):
                    Self.log.error("Couldn’t clear \(domain.rawValue): \(message)")
                }
            } else {
                results[domain] = .cleared
            }
        }
        return results
    }

    private func instrumentsChanged() {
        instrumentsTask?.cancel()
        let delay = instrumentDebounce
        instrumentsTask = Task { @MainActor [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled, let self else { return }
            let applied = await self.applyInstrumentPolicy(resync: true)
            let synced = await self.probeSyncedInstruments()
            guard !Task.isCancelled else { return }
            if applied {
                await self.reconcileDiskInstruments(synced)
            } else {
                self.setSyncedInstruments(synced)
            }
        }
    }

    /// Returns `false` only when pruning or trash cleanup threw so the same tick does not double-attempt disk cleanup.
    @discardableResult
    private func applyInstrumentPolicy(resync: Bool) async -> Bool {
        let current = SyncInstrumentSnapshot.current()
        pendingInstruments = current
        let previous = appliedInstruments
        let policyChanged = current != previous
        guard policyChanged || needsInstrumentPruneRetry else { return true }
        let scopeChanged = needsInstrumentPruneRetry
            || current.onlySelected != previous.onlySelected
            || (current.onlySelected && current.visible != previous.visible)
        var succeeded = true
        if current.enabled, scopeChanged {
            let excluded = current.onlySelected
                ? Set(Instrument.allCases).subtracting(current.visible) : []
            let cancelledGlobal = !excluded.isEmpty && engines[.topSongLeaderboards] != nil
            if cancelledGlobal {
                engines[.topSongLeaderboards]?.cancelForClear()
            }
            do {
                try await instrumentClear(excluded)
                try instrumentTrashSweep()
                instrumentClearError = nil
                needsInstrumentPruneRetry = false
                appliedInstruments = current
                lastSyncedInstruments.subtract(excluded)
            } catch {
                succeeded = false
                needsInstrumentPruneRetry = true
                instrumentClearError = error.localizedDescription
                Self.log.error("Couldn’t clear excluded instruments: \(error.localizedDescription)")
            }
            await instrumentStorage()
            if succeeded, (resync && policyChanged) || cancelledGlobal {
                scheduleResyncWhenOnline(.topSongLeaderboards)
            }
            if cancelledGlobal {
                scheduleResyncWhenOnline(.topGlobalLeaderboards)
            }
        } else if needsInstrumentPruneRetry {
            do {
                try instrumentTrashSweep()
                instrumentClearError = nil
                needsInstrumentPruneRetry = false
                appliedInstruments = current
            } catch {
                succeeded = false
                needsInstrumentPruneRetry = true
                instrumentClearError = error.localizedDescription
                Self.log.error("Couldn’t clean up pruned instrument trash: \(error.localizedDescription)")
            }
            await instrumentStorage()
        } else {
            appliedInstruments = current
        }
        setSyncedInstruments(lastSyncedInstruments)
        refresh()
        return succeeded
    }

    /// Prune excluded instruments and orphaned trash still on disk (for example after termination mid-debounce or failed unlink).
    private func reconcileDiskInstruments(_ synced: Set<Instrument>) async {
        let current = SyncInstrumentSnapshot.current()
        let excluded: Set<Instrument> = (current.enabled && current.onlySelected)
            ? Set(Instrument.allCases).subtracting(current.visible)
            : []
        let remainingExcluded = synced.intersection(excluded)
        if remainingExcluded.isEmpty {
            do {
                try instrumentTrashSweep()
                let hadError = instrumentClearError != nil || needsInstrumentPruneRetry
                if current == appliedInstruments {
                    instrumentClearError = nil
                    needsInstrumentPruneRetry = false
                }
                setSyncedInstruments(synced)
                if hadError { refresh() }
            } catch {
                needsInstrumentPruneRetry = true
                instrumentClearError = error.localizedDescription
                Self.log.error("Couldn’t clean up pruned instrument trash: \(error.localizedDescription)")
                await instrumentStorage()
                setSyncedInstruments(synced)
                refresh()
            }
            return
        }
        let cancelledGlobal = engines[.topSongLeaderboards] != nil
        engines[.topSongLeaderboards]?.cancelForClear()
        var succeeded = false
        do {
            try await instrumentClear(excluded)
            instrumentClearError = nil
            needsInstrumentPruneRetry = false
            appliedInstruments = current
            await instrumentStorage()
            setSyncedInstruments(synced.subtracting(excluded))
            succeeded = true
        } catch {
            needsInstrumentPruneRetry = true
            instrumentClearError = error.localizedDescription
            Self.log.error("Couldn’t clear excluded instruments: \(error.localizedDescription)")
            await instrumentStorage()
            setSyncedInstruments(synced)
        }
        refresh()
        if cancelledGlobal {
            if succeeded {
                scheduleResyncWhenOnline(.topSongLeaderboards)
            }
            scheduleResyncWhenOnline(.topGlobalLeaderboards)
        }
    }

    /// Resolve actual disk inventory before a proposed pruning operation can commit.
    func instrumentPruningRequiresConfirmation() async -> Bool {
        let synced = await probeSyncedInstruments()
        setSyncedInstruments(synced)
        return hasSyncedHiddenInstruments
    }

    private func probeSyncedInstruments() async -> Set<Instrument> {
        if let instrumentProbeTask { return await instrumentProbeTask.value }
        let probe = instrumentProbe
        let task = Task { @MainActor [weak self] in
            let instruments = await probe()
            self?.instrumentProbeTask = nil
            return instruments
        }
        instrumentProbeTask = task
        return await task.value
    }

    /// Observe both Settings renderers and apply pruning/sync when the selection changes.
    func settingsChanged() {
        var reenabledDomains = Set<SyncDomainID>()
        for domain in SyncDomainID.allCases where domain != .songs && domain != .albumArt {
            let nowEnabled = SyncDomainSettings.setting(for: domain)?.value() == true
            let wasEnabled = structuredDomainEnabled[domain] ?? nowEnabled
            structuredDomainEnabled[domain] = nowEnabled
            if !wasEnabled, nowEnabled { reenabledDomains.insert(domain) }
            if wasEnabled, !nowEnabled, let reconciler = disabledDomainReconciler {
                Task { @MainActor in await reconciler() }
            }
        }
        pendingReconnectDomains = pendingReconnectDomains.filter {
            SyncDomainSettings.setting(for: $0)?.value() == true
        }
        for domain in reenabledDomains {
            scheduleResyncWhenOnline(domain)
        }
        if !reenabledDomains.isEmpty {
            refresh()
        }
        let current = SyncInstrumentSnapshot.current()
        if current != pendingInstruments || needsInstrumentPruneRetry {
            pendingInstruments = current
            instrumentsChanged()
        }
    }

    private func flushPendingReconnectDomains() {
        guard connectivity == .online, !pendingReconnectDomains.isEmpty else { return }
        for domain in Array(pendingReconnectDomains) where !isClearing(domain) {
            guard SyncDomainSettings.setting(for: domain)?.value() == true else {
                pendingReconnectDomains.remove(domain)
                continue
            }
            if let engine = engines[domain] {
                pendingReconnectDomains.remove(domain)
                engine.syncIfNotBackedOff()
            }
        }
    }

    private func observeConnectivity() {
        withObservationTracking {
            if let artwork = connectivitySource as? ArtworkConnectivitySource {
                _ = ArtworkNetworkStatus.shared.pathKnown
                _ = ArtworkNetworkStatus.shared.pathSatisfied
                _ = artwork.state
            } else {
                _ = connectivitySource.state
            }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.connectivity = self.connectivitySource.state
                if self.connectivity == .offline { self.updateIndicator(force: true) }
                self.flushPendingReconnectDomains()
                if self.needsInstrumentPruneRetry { self.instrumentsChanged() }
                if let reconciler = self.disabledDomainReconciler {
                    Task { @MainActor in await reconciler() }
                }
                self.refresh()
                self.observeConnectivity()
            }
        }
    }

    func refreshConnectivity() {
        let previous = connectivity
        connectivity = connectivitySource.state
        if previous != .offline, connectivity == .offline { updateIndicator(force: true) }
        flushPendingReconnectDomains()
        if needsInstrumentPruneRetry { instrumentsChanged() }
        if let reconciler = disabledDomainReconciler {
            Task { @MainActor in await reconciler() }
        }
        refresh()
    }

    /// Background a scene without allowing a later activity refresh to re-show its indicator.
    func sceneBackgrounded(_ backgrounded: Bool) {
        sceneBackgrounded = backgrounded
        if backgrounded {
            updateIndicator(force: true)
        } else {
            updateIndicator()
            if needsInstrumentPruneRetry { instrumentsChanged() }
            if let reconciler = disabledDomainReconciler {
                Task { @MainActor in await reconciler() }
            }
        }
    }

    /// Hide synchronously for clear operations and lifecycle events without waiting for a fade.
    func hideIndicatorImmediately() { updateIndicator(force: true) }

    /// WS-4 can publish its disk instrument inventory without forcing UIKit to read disk.
    func setSyncedInstruments(_ instruments: Set<Instrument>) {
        lastSyncedInstruments = instruments
        hasSyncedHiddenInstruments = !instruments.isSubset(of: FestivalLaunchResets.visibleInstruments())
    }

    private func observe(_ engine: any SyncDomainEngine) {
        guard !tracking.contains(engine.domain) else { return }
        let domain = engine.domain
        guard let token = registrations[domain] else { return }
        tracking.insert(domain)
        withObservationTracking {
            _ = engine.activity
            _ = engine.lastCompleted
            _ = engine.isColdOrBulk
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.registrations[domain] == token else { return }
                guard let engine = self.engines[domain] else { return }
                self.tracking.remove(domain)
                self.refresh()
                self.observe(engine)
            }
        }
    }

    private func refresh() {
        let domains = engines.mapValues(\.activity)
        let active = Set(domains.compactMap { domain, state in
            if case .syncing = state { return domain }; return nil
        })
        if !lastRunWasActive && !active.isEmpty {
            runDomains = active
            progress = .init()
            if manualDomains.isEmpty { lastRunWasManual = false }
        }
        runDomains.formUnion(active)
        let manual = !manualDomains.isEmpty
        let cold = engines.values.contains { engine in
            if case .syncing = engine.activity { return engine.isColdOrBulk }
            return false
        }
        progress = OverallSyncProgress.aggregate(domains, runDomains: runDomains, previous: progress,
                                                isManualRun: manual, isColdOrBulk: cold)
        if !active.isEmpty { lastRunWasActive = true }
        if manual && active.isEmpty {
            let unsettled = manualDomains.contains { domain in
                guard let state = domains[domain] else { return false }
                if case .syncing = state { return true }; return false
            }
            if !unsettled {
                isManualSyncInFlight = false
                manualDomains.removeAll()
                if progress.phase == .complete { manualCompletionCount += 1 }
            }
        }
        if active.isEmpty {
            lastRunWasActive = false
            runDomains.removeAll()
        }
        updateIndicator()
    }

    private func updateIndicator(force: Bool = false) {
        let now = Date()
        let reduceMotion = UserDefaults.standard.bool(forKey: "fst.accessibility.reduceMotion")
        let forced = force || connectivity == .offline || sceneBackgrounded
        let result = indicatorState.advance(isBusy: isBusy, manual: isManualSyncInFlight,
            forceHideImmediately: forced, reduceMotion: reduceMotion, now: now)
        if forced || reduceMotion {
            indicatorHidesImmediately = true
        } else if case .fadingOut = result.state {
            indicatorHidesImmediately = false
        } else if case .hidden = result.state {
            if case .fadingOut = indicatorState {} else { indicatorHidesImmediately = true }
        } else if case .visible = result.state {
            indicatorHidesImmediately = true
        }
        indicatorState = result.state
        indicatorVisible = indicatorState.isVisible
        indicatorTask?.cancel()
        if let deadline = result.nextDeadline {
            indicatorTask = Task { @MainActor [weak self] in
                let delay = max(0, deadline.timeIntervalSinceNow)
                try? await Task.sleep(for: .milliseconds(Int(delay * 1000) + 1))
                guard !Task.isCancelled else { return }
                self?.updateIndicator()
            }
        }
    }
}
