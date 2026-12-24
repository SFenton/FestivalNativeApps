import Foundation
import FestivalCore

/// Shared copy for a blocked offline enable and a destructive structured-domain disable.
enum SyncOfflineEnableNotice {
    static let title = "You're Offline"
    static let dismissLabel = "OK"
    static let dismissID = "fst.settings.sync.offline.ok"
    static func message(_ domain: SyncDomainID, instruments: Bool = false) -> String {
        instruments ? "Connect to the internet to sync all instruments."
            : "Connect to the internet to turn on \(domain.areaName)."
    }
}

enum DisableSyncAreaConfirmation {
    static let cancelLabel = "Cancel"
    static let confirmLabel = "Turn Off"
    static func title(_ domain: SyncDomainID) -> String { "Disable \(domain.areaName)?" }
    static func message(_ domain: SyncDomainID) -> String {
        let noun = switch domain {
        case .selectedProfileScores: "scores"
        case .topSongLeaderboards: "song leaderboard scores"
        case .topGlobalLeaderboards: "global leaderboard scores"
        case .selectedProfileRivals: "rivals"
        case .offlineSuggestions: "song suggestions"
        default: "data"
        }
        return "Saved \(noun) on this device will be removed, and related pages won't be available offline until you turn this back on while online."
    }
    static func confirmID(_ domain: SyncDomainID) -> String { "fst.settings.sync.\(domain.rawValue).turn-off.confirm" }
}

enum SelectedInstrumentsSyncConfirmation {
    static let title = "Sync Selected Instruments Only?"
    static let message = "Saved leaderboard scores for hidden instruments will be removed."
    static let confirmLabel = "Sync Selected Instruments"
}

/// Shared per-domain clear confirmation, including an offline re-sync disclosure.
enum ClearStructuredSyncConfirmation {
    static let cancelLabel = "Cancel"
    static let confirmLabel = "Clear"
    static func title(_ domain: SyncDomainID) -> String { "Clear \(domain.areaName)?" }
    static func message(connectivity: SyncConnectivityState, enabled: Bool) -> String {
        "This will clear saved data on this device."
            + (connectivity == .offline && enabled ? " It will re-sync when you are online." : "")
    }
    static func confirmID(_ domain: SyncDomainID) -> String { "fst.settings.sync-storage.\(domain.rawValue).clear.confirm" }
}

/// The single Settings progress/paused presentation, including nil indeterminate work.
enum SyncSettingsProgress {
    /// Whether the Sync Status row shows the indeterminate download arc beside its value
    /// (owner decision 2026-12-23, R46): only while a sync is actively running and the
    /// device is online. Paused, failed, up-to-date and offline states show text only.
    ///
    /// - Parameters:
    ///   - progress: The aggregated sync progress.
    ///   - connectivity: The current connectivity state.
    /// - Returns: True only for `.syncing` while not offline.
    static func showsSyncingArc(_ progress: OverallSyncProgress, connectivity: SyncConnectivityState) -> Bool {
        progress.phase == .syncing && connectivity != .offline
    }

    static func presentation(
        _ progress: OverallSyncProgress,
        artwork: ArtworkSyncProgress? = nil,
        imageArtOnCellular: Bool = false
    ) -> ArtworkSyncPresentation {
        let names = progress.activeDomains.map(\.areaName).joined(separator: ", ")
        let percent = progress.fraction.map { Double(Int($0 * 100)) }
        switch progress.phase {
        case .syncing:
            return .init(title: "Syncing", count: "", percent: percent, spokenValue:
                percent.map { "Sync, \(Int($0)) percent, \(names)" } ?? "Syncing \(names)", footnote: names.isEmpty ? nil : names)
        case let .paused(reason):
            let artworkPausedReason: ArtworkSyncPauseReason? = if case let .paused(artReason) = artwork?.phase { artReason } else { nil }
            let isArtworkPause = artworkPausedReason?.rawValue == reason.rawValue
            let unavailableArtworkCount: Int? = if isArtworkPause, reason == .itemsUnavailable, let artwork {
                max(0, artwork.total - artwork.cached)
            } else {
                nil
            }
            let detail = reason.settingsDetail(
                imageArtOnCellular: isArtworkPause && imageArtOnCellular,
                unavailableArtworkCount: unavailableArtworkCount
            )
            return .init(title: reason == .itemsUnavailable ? "Sync Incomplete" : "Sync Paused",
                count: "", percent: nil, spokenValue: detail, footnote: detail)
        case .failed:
            return .init(title: "Sync Failed", count: "", percent: nil,
                spokenValue: "Sync Failed — Tap Sync Now to retry", footnote: "Tap Sync Now to retry.")
        default:
            return .init(title: "Up to Date", count: "", percent: nil,
                spokenValue: progress.lastCompleted.map { "Last synced \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Up to Date",
                footnote: progress.lastCompleted.map { "Last synced \($0.formatted(date: .abbreviated, time: .shortened))" })
        }
    }
}
