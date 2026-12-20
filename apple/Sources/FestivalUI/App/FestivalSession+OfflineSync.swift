import Foundation
import FestivalCore

// MARK: - Offline sync session

extension FestivalSession {
    /// Start both structured engines without tying them to Album Art Sync.
    public func startOfflineSync() {
        offlineGlobalSyncEngine.start()
        offlineSubjectSyncEngine.start()
    }

    /// Shared foreground/network policy, independent of Album Art Sync.
    func offlinePause(bytes: Int64) -> SyncPauseReason? {
        let network = ArtworkNetworkStatus.shared
        return SyncNetworkPolicy.pause(bytes: bytes, satisfied: syncActivity.connectivity == .online,
            cellular: network.isExpensive, syncOnCellular: ArtworkSettingsKey.bool(.syncOnCellular, default: false),
            lowData: network.isConstrained, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            foreground: !syncActivity.isSceneBackgrounded)
    }

    /// Match URLSession flags to the structured policy, never to Album Art Sync.
    func offlineBlobPolicy(bytes: Int64) -> SyncRequestPolicy {
        let network = ArtworkNetworkStatus.shared
        return .offlineBlob(
            allowsCellular: !network.isExpensive || bytes <= 16_000_000 || ArtworkSettingsKey.bool(.syncOnCellular, default: false),
            allowsConstrained: !network.isConstrained || bytes <= 16_000_000
        )
    }
}
