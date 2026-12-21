import Foundation
import FestivalCore

/// Visible and spoken copy derived from one album-art sync progress snapshot.
struct ArtworkSyncPresentation: Equatable {
    let title: String
    let count: String
    let percent: Double
    let spokenValue: String
    let footnote: String?

    /// Build the Settings row, or nil when completion/idle/disabled should collapse it.
    ///
    /// - Parameter progress: Current app-owned sync state.
    /// - Returns: One canonical progress row presentation.
    static func content(
        for progress: ArtworkSyncProgress, imageArtOnCellular: Bool
    ) -> Self? {
        let paused: ArtworkSyncPauseReason?
        switch progress.phase {
        case .syncing:
            paused = nil
        case let .paused(reason):
            if reason == .backgrounded, progress.total == 0 { return nil }
            paused = reason
        default:
            return nil
        }
        guard progress.total == 0 || progress.cached < progress.total else { return nil }
        let percentValue = progress.cached < progress.total
            ? min(99, Int((progress.fraction * 100).rounded())) : 0
        let footnote: String?
        if progress.total == 0, paused == nil {
            footnote = "Checking for updates…"
        } else if let paused {
            footnote = paused.settingsFootnote(
                imageArtOnCellular: imageArtOnCellular,
                unavailableCount: max(0, progress.total - progress.cached)
            )
        } else {
            footnote = nil
        }
        let title = paused == .itemsUnavailable
            ? "Sync Incomplete" : paused == nil ? "Syncing" : "Sync Paused"
        let count = progress.total == 0 ? "" : "\(progress.cached) of \(progress.total)"
        let spoken: String
        if progress.total == 0 {
            spoken = footnote ?? title
        } else {
            spoken = "\(percentValue)%, \(progress.cached) of \(progress.total) covers"
                + (footnote.map { ", \($0)" } ?? "")
        }
        return Self(
            title: title, count: count, percent: Double(percentValue),
            spokenValue: spoken, footnote: footnote
        )
    }

    /// Delay exposing a newly active sync row without hiding first-sync or bulk work.
    static func revealDelay(
        for progress: ArtworkSyncProgress,
        syncStartedAt: ContinuousClock.Instant?,
        now: ContinuousClock.Instant = .now,
        cachedStorageCount: Int,
        isDebugOverride: Bool = false
    ) -> Duration? {
        switch progress.phase {
        case .disabled, .idle, .complete:
            return nil
        case .paused:
            return .zero
        case .syncing:
            break
        }
        let remaining = progress.total - progress.cached
        if isDebugOverride || cachedStorageCount == 0 || remaining >= 10 {
            return .zero
        }
        if let syncStartedAt, now - syncStartedAt >= .seconds(1) {
            return .zero
        }
        guard let syncStartedAt else { return .seconds(1) }
        return max(.zero, syncStartedAt.advanced(by: .seconds(1)) - now)
    }

    /// Whether a completion transition follows progress that this row revealed.
    static func shouldAnnounceCompletion(
        old: ArtworkSyncPhase, new: ArtworkSyncPhase, revealed: Bool
    ) -> Bool {
        guard revealed, new == .complete else { return false }
        switch old {
        case .syncing, .paused:
            return true
        case .disabled, .idle, .complete:
            return false
        }
    }

    /// Build the renderer task identity without allowing nil completion tails to reopen.
    static func appearanceKey(
        for progress: ArtworkSyncProgress,
        syncEnabled: Bool,
        imageArtOnCellular: Bool,
        immediate: Bool
    ) -> String {
        guard syncEnabled else { return "disabled" }
        guard content(
            for: progress, imageArtOnCellular: imageArtOnCellular
        ) != nil else { return "hidden" }
        switch progress.phase {
        case .syncing:
            return immediate ? "syncing-immediate" : "syncing-delayed"
        case let .paused(reason):
            return "paused-\(reason.rawValue)"
        case .disabled, .idle, .complete:
            return "hidden"
        }
    }
}

extension ArtworkSyncPauseReason {
    func settingsFootnote(
        imageArtOnCellular: Bool, unavailableCount: Int
    ) -> String {
        switch self {
        case .waitingForWiFi:
            imageArtOnCellular
                ? "Sync resumes on Wi-Fi. Art you view on cellular is still saved."
                : "Sync resumes on Wi-Fi, or turn on Sync on Cellular."
        case .lowDataMode:
            "Paused — Low Data Mode is on."
        case .lowPowerMode:
            "Paused — Low Power Mode is on."
        case .offline:
            "Waiting for network connection."
        case .backgrounded:
            "Sync resumes when Festival Score Tracker is active."
        case .backoff:
            "Some downloads didn’t finish. Sync retries automatically."
        case .signInRequired:
            "This Wi-Fi network may need you to sign in. Sync resumes once you’re online."
        case .unreachable:
            "Can’t reach Festival Score Tracker right now. Sync retries automatically."
        case .timedOut:
            "Sync timed out. Sync retries automatically."
        case .itemsUnavailable:
            unavailableCount == 1
                ? "1 cover couldn’t be downloaded. Sync will try again later."
                : "\(unavailableCount) covers couldn’t be downloaded. Sync will try again later."
        }
    }
}

/// Shared copy and identifiers for the destructive album-art clear confirmation.
enum ClearSyncedDataConfirmation {
    static let title = "Clear Album Art?"
    static let cancelLabel = "Cancel"
    static let confirmLabel = "Clear"
    static let cancelID = "fst.settings.sync.clear.cancel"
    static let confirmID = "fst.settings.sync.clear.confirm"

    static func message(syncEnabled: Bool) -> String {
        syncEnabled
            ? "This will clear your album art from your local device and trigger a re-sync. "
                + "Are you sure you want to continue?"
            : "This will clear your album art from your local device. "
                + "Are you sure you want to continue?"
    }
}

/// Shared copy and identifiers for clearing both always-on Songs and artwork data.
enum ClearAllSyncedDataConfirmation {
    static let title = "Clear All Synced Data?"
    static let cancelLabel = "Cancel"
    static let confirmLabel = "Clear"
    static let cancelID = "fst.settings.sync.clear-all.cancel"
    static let confirmID = "fst.settings.sync.clear-all.confirm"

    static func message(syncEnabled: Bool) -> String {
        syncEnabled
            ? "This will clear your song list and album art from your local device and trigger a re-sync. "
                + "Are you sure you want to continue?"
            : "This will clear your song list and album art from your local device and re-sync your song list. "
                + "Are you sure you want to continue?"
    }
}

/// Shared copy and identifiers when disabling Album Art Sync.
enum DisableAlbumArtSyncConfirmation {
    static let title = "Disable Album Art Sync?"
    static let message =
        "Local album art already saved on this device will stay here until you clear it manually. "
        + "Are you sure you want to continue?"
    static let cancelLabel = "Cancel"
    static let confirmLabel = "Turn Off"
    static let cancelID = "fst.settings.sync.turn-off.cancel"
    static let confirmID = "fst.settings.sync.turn-off.confirm"
}
