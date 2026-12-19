import Foundation

/// The independently managed synchronization areas.
public enum SyncDomainID: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case songs = "songs"
    case albumArt = "album-art"
    case selectedProfileScores = "selected-scores"
    case topSongLeaderboards = "song-leaderboards"
    case topGlobalLeaderboards = "global-leaderboards"
    case selectedProfileRivals = "selected-rivals"
    case offlineSuggestions = "offline-suggestions"

    public var id: String { rawValue }
    public var isToggleable: Bool { self != .songs }
    /// Whether this domain persists its own local storage rather than deriving data from other synced domains.
    public var ownsStorage: Bool { self != .offlineSuggestions }
    public var areaName: String {
        switch self {
        case .songs: "Songs Catalogue"
        case .albumArt: "Album Art Sync"
        case .selectedProfileScores: "Selected Player & Band Scores"
        case .topSongLeaderboards: "Top Song Leaderboard Scores"
        case .topGlobalLeaderboards: "Top Global Leaderboard Scores"
        case .selectedProfileRivals: "Selected Player & Band Rivals"
        case .offlineSuggestions: "Offline Suggestions"
        }
    }
}

public enum SyncConnectivityState: Equatable, Sendable { case unknown, online, offline }

/// All existing artwork pause reasons, with a stable cross-domain precedence.
public enum SyncPauseReason: String, Codable, Equatable, Hashable, Sendable {
    case offline, waitingForWiFi, lowDataMode, lowPowerMode, backgrounded
    case backoff, signInRequired, unreachable, timedOut, itemsUnavailable, unsupported

    public var precedence: Int {
        switch self {
        case .offline: 0
        case .waitingForWiFi: 1
        case .lowDataMode: 2
        case .lowPowerMode: 3
        case .signInRequired: 4
        case .backgrounded: 5
        case .unreachable: 6
        case .timedOut: 7
        case .backoff: 8
        case .itemsUnavailable: 9
        case .unsupported: 10
        }
    }

    /// Settings detail for a paused domain; artwork and structured data share this copy.
    public var settingsDetail: String {
        settingsDetail(imageArtOnCellular: false, unavailableArtworkCount: nil)
    }

    /// Settings detail for a paused domain, preserving artwork cellular and unavailable-cover wording when applicable.
    public func settingsDetail(imageArtOnCellular: Bool, unavailableArtworkCount: Int?) -> String {
        switch self {
        case .offline:
            return "Waiting for network connection."
        case .waitingForWiFi:
            return imageArtOnCellular
                ? "Sync resumes on Wi-Fi. Art you view on cellular is still saved."
                : "Sync resumes on Wi-Fi, or turn on Sync on Cellular."
        case .lowDataMode:
            return "Paused — Low Data Mode is on."
        case .lowPowerMode:
            return "Paused — Low Power Mode is on."
        case .backgrounded:
            return "Sync resumes when Festival Score Tracker is active."
        case .backoff:
            return "Some downloads didn’t finish. Sync retries automatically."
        case .signInRequired:
            return "This Wi-Fi network may need you to sign in. Sync resumes once you’re online."
        case .unreachable:
            return "Can’t reach Festival Score Tracker right now. Sync retries automatically."
        case .timedOut:
            return "Sync timed out. Sync retries automatically."
        case .itemsUnavailable:
            if let count = unavailableArtworkCount, count > 0 {
                return count == 1
                    ? "1 cover couldn’t be downloaded. Sync will try again later."
                    : "\(count) covers couldn’t be downloaded. Sync will try again later."
            }
            return "Some items couldn’t be downloaded. Sync will try again later."
        case .unsupported:
            return "This server does not support offline sync for this category yet."
        }
    }
}

public struct SyncDomainProgress: Equatable, Sendable {
    public var completed: Int
    public var total: Int
    public init(completed: Int, total: Int) { self.completed = completed; self.total = total }
}

public enum SyncDomainActivity: Equatable, Sendable {
    case disabled
    case idle(lastCompleted: Date?)
    case syncing(SyncDomainProgress?)
    case paused(SyncPauseReason)
    case failed
}

public enum SyncClearResult: Equatable, Sendable { case cleared, busy, failed(String) }

/// Overall synchronization, including monotonic progress through a single run.
public struct OverallSyncProgress: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle, syncing, paused(SyncPauseReason), failed, complete
    }
    public var phase: Phase
    public var fraction: Double?
    public var activeDomains: [SyncDomainID]
    public var lastCompleted: Date?
    public var isManualRun: Bool
    public var isColdOrBulk: Bool

    public init(phase: Phase = .idle, fraction: Double? = nil, activeDomains: [SyncDomainID] = [],
                lastCompleted: Date? = nil, isManualRun: Bool = false, isColdOrBulk: Bool = false) {
        self.phase = phase; self.fraction = fraction; self.activeDomains = activeDomains
        self.lastCompleted = lastCompleted; self.isManualRun = isManualRun; self.isColdOrBulk = isColdOrBulk
    }

    /// Aggregate one run, preserving its highest observed fraction as domains join.
    public static func aggregate(_ domains: [SyncDomainID: SyncDomainActivity], runDomains: Set<SyncDomainID>,
                                 previous: OverallSyncProgress?, isManualRun: Bool,
                                 isColdOrBulk: Bool) -> OverallSyncProgress {
        let active = SyncDomainID.allCases.filter {
            if case .syncing = domains[$0] { return true }; return false
        }
        let included = runDomains.union(active).filter { domain in
            if case .disabled = domains[domain] { return false }
            return true
        }
        let last = domains.values.compactMap { state -> Date? in
            if case let .idle(date) = state { return date }; return nil
        }.max()
        guard !active.isEmpty else {
            let reasons = domains.values.compactMap { state -> SyncPauseReason? in
                if case let .paused(reason) = state { return reason }; return nil
            }
            let phase: Phase
            if let reason = reasons.min(by: { $0.precedence < $1.precedence }) { phase = .paused(reason) }
            else if domains.values.contains(.failed) { phase = .failed }
            else if previous?.phase == .syncing, (included.union(Set(previous?.activeDomains ?? []))).contains(where: {
                if case .idle = domains[$0] { return true }; return false
            }) { phase = .complete }
            else { phase = .idle }
            return .init(phase: phase, fraction: phase == .complete ? 1 : nil,
                         lastCompleted: last, isManualRun: isManualRun, isColdOrBulk: isColdOrBulk)
        }
        var determinate = false
        var sum = 0.0
        for domain in included {
            switch domains[domain] {
            case let .syncing(progress?):
                determinate = true
                sum += min(1, max(0, Double(progress.completed) / Double(max(1, progress.total))))
            case .syncing(nil): break
            case .idle: sum += 1; determinate = true
            default: break
            }
        }
        let previousFraction = previous?.phase == .syncing ? previous?.fraction : nil
        let fraction = determinate && !included.isEmpty
            ? max(previousFraction ?? 0, sum / Double(included.count)) : previousFraction
        return .init(phase: .syncing, fraction: fraction, activeDomains: active, lastCompleted: last,
                     isManualRun: isManualRun, isColdOrBulk: isColdOrBulk)
    }
}

/// Domain preference policy; storage is explicit so UIKit and SwiftUI share it.
public enum SyncDomainSettings: String, CaseIterable, Sendable {
    case albumArt = "fst.settings.syncEnabled"
    case selectedProfileScores = "fst.settings.sync.selectedProfileScoresEnabled"
    case topSongLeaderboards = "fst.settings.sync.topSongLeaderboardsEnabled"
    case topGlobalLeaderboards = "fst.settings.sync.topGlobalLeaderboardsEnabled"
    case selectedProfileRivals = "fst.settings.sync.selectedProfileRivalsEnabled"
    case offlineSuggestions = "fst.settings.sync.offlineSuggestionsEnabled"
    case selectedInstrumentsOnly = "fst.settings.sync.topSongLeaderboards.selectedInstrumentsOnly"

    public var domain: SyncDomainID? {
        switch self {
        case .albumArt: .albumArt
        case .selectedProfileScores: .selectedProfileScores
        case .topSongLeaderboards: .topSongLeaderboards
        case .topGlobalLeaderboards: .topGlobalLeaderboards
        case .selectedProfileRivals: .selectedProfileRivals
        case .offlineSuggestions: .offlineSuggestions
        case .selectedInstrumentsOnly: nil
        }
    }
    public var defaultValue: Bool { self != .selectedInstrumentsOnly }
    public var identifier: String {
        if self == .albumArt { return "fst.settings.sync" }
        if self == .selectedInstrumentsOnly { return "fst.settings.sync.song-leaderboards.selected-instruments-only" }
        return "fst.settings.sync.\(domain?.rawValue ?? "")"
    }
    public static func setting(for domain: SyncDomainID) -> Self? { allCases.first { $0.domain == domain } }
    public func value(in store: UserDefaults = .standard) -> Bool {
        store.object(forKey: rawValue) as? Bool ?? defaultValue
    }
}

/// Offline changes may narrow data, but cannot broaden a structured domain.
public enum SyncEnableGuard {
    public enum Decision: Equatable, Sendable { case allow, blockOffline }
    public static func decision(action: SyncEnableAction, connectivity: SyncConnectivityState) -> Decision {
        guard connectivity == .offline, action.broadens else { return .allow }
        return .blockOffline
    }
}

public struct SyncEnableAction: Equatable, Sendable {
    public let domain: SyncDomainID
    public let enabled: Bool
    public let selectedInstrumentsOnly: Bool?
    public init(domain: SyncDomainID, enabled: Bool, selectedInstrumentsOnly: Bool? = nil) {
        self.domain = domain; self.enabled = enabled; self.selectedInstrumentsOnly = selectedInstrumentsOnly
    }

    public var broadens: Bool {
        guard domain != .songs, domain != .albumArt else { return false }
        if let selectedInstrumentsOnly { return !selectedInstrumentsOnly }
        return enabled
    }
}

/// Structured offline network policy; Songs never uses this policy.
public enum SyncNetworkPolicy {
    public static func pause(bytes: Int64, satisfied: Bool, cellular: Bool, syncOnCellular: Bool,
                             lowData: Bool, lowPower: Bool, foreground: Bool = true) -> SyncPauseReason? {
        if !satisfied { return .offline }
        if !foreground { return .backgrounded }
        if bytes > 16_000_000 && cellular && !syncOnCellular { return .waitingForWiFi }
        if bytes > 16_000_000 && lowData { return .lowDataMode }
        if bytes > 8_000_000 && lowPower { return .lowPowerMode }
        return nil
    }
    public static func allows(bytes: Int64, satisfied: Bool, cellular: Bool, syncOnCellular: Bool,
                              lowData: Bool, lowPower: Bool) -> Bool {
        guard satisfied else { return false }
        if bytes <= 8_000_000 { return true }
        if bytes > 16_000_000 { return (!cellular || syncOnCellular) && !lowData && !lowPower }
        return !lowPower
    }
}
