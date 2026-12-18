import Foundation
import FestivalCore

// MARK: - Offline domain facades

/// A single observable Settings domain backed by a shared engine.
@MainActor
final class OfflineDomainEngineFacade: SyncDomainEngine {
    let domain: SyncDomainID
    private let owner: any SyncDomainEngine
    private let state: @MainActor () -> SyncDomainActivity
    private let completed: @MainActor () -> Date?
    private let cold: @MainActor () -> Bool
    private let running: @MainActor () -> Bool
    var activity: SyncDomainActivity { state() }
    var lastCompleted: Date? { completed() }
    var isColdOrBulk: Bool { cold() }
    var isRunning: Bool { running() }
    init(domain: SyncDomainID, owner: any SyncDomainEngine, state: @escaping @MainActor () -> SyncDomainActivity,
         completed: @escaping @MainActor () -> Date?, cold: @escaping @MainActor () -> Bool,
         running: @escaping @MainActor () -> Bool = { false }) {
        self.domain = domain; self.owner = owner; self.state = state; self.completed = completed; self.cold = cold; self.running = running
    }
    func syncNow() { owner.syncNow() }
    func syncIfNotBackedOff() { owner.syncIfNotBackedOff() }
    func cancelForClear() { owner.cancelForClear() }
    func clear() async -> SyncClearResult { await owner.clear(domain) }
}

/// Suggestions own no SQLite bytes and are always a clean clear.
@MainActor
final class OfflineSuggestionsDomainFacade: SyncDomainEngine {
    let domain = SyncDomainID.offlineSuggestions
    var activity: SyncDomainActivity { SyncDomainSettings.offlineSuggestions.value() ? .idle(lastCompleted: nil) : .disabled }
    var lastCompleted: Date? { nil }
    func syncNow() {}
    func cancelForClear() {}
    func clear() async -> SyncClearResult { .cleared }
}
