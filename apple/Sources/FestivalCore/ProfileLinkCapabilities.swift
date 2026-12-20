import Foundation

/// The available identity tier, shared by all profile tile and row consumers.
public enum OfflineProfileTier: Equatable, Sendable {
    case selectedSynced, selectedUnsynced, leaderboardSummary, unknown

    public static func resolve(isSelectedSubject: Bool, presence: OfflineEntityPresence) -> Self {
        if isSelectedSubject {
            if case .selectedPack = presence { return .selectedSynced }
            return .selectedUnsynced
        }
        return presence == .summary ? .leaderboardSummary : .unknown
    }
}

/// The data behind a profile link, independent of its exact navigation target.
public enum PlayerStatLinkOfflineKind: Equatable, Sendable {
    case scoreNavigation
    case ranking(targetPage: Int)
}

/// The calm accessibility explanation for a gated tile.
public enum OfflineGateReason: Equatable, Sendable {
    case scoresOnlineOnly
    case rankingsBeyondTopN(limit: Int)
    case rankingsNotSynced

    public var hint: String {
        switch self {
        case .scoresOnlineOnly: "Scores are available when online."
        case let .rankingsBeyondTopN(limit): "Only the Top \(limit) rankings are available offline."
        case .rankingsNotSynced: "Rankings are not synced for offline viewing."
        }
    }
}

/// A nil link stays plain; an enabled or gated link preserves the same button identity.
public enum TileLinkState: Equatable, Sendable {
    case none
    case enabled(PlayerStatLink)
    case gated(PlayerStatLink, OfflineGateReason)

    public var link: PlayerStatLink? {
        switch self {
        case .none: nil
        case let .enabled(link), let .gated(link, _): link
        }
    }

    public var isGated: Bool { if case .gated = self { return true }; return false }
    public var hint: String? { if case let .gated(_, reason) = self { return reason.hint }; return nil }
}

/// Pure tile and identity navigation policy for both Apple renderers.
public enum ProfileLinkCapabilities {
    public static func resolve(tier: OfflineProfileTier, connectivity: SyncConnectivityState,
                               globalBoardsLocal: Bool, localPageLimit: Int = OfflineSyncLimits.maxOfflinePage) -> (PlayerStatLink?) -> TileLinkState {
        resolve(tier: tier, connectivity: connectivity, isRankingAvailable: { _ in globalBoardsLocal }, localPageLimit: localPageLimit)
    }

    public static func resolve(tier: OfflineProfileTier, connectivity: SyncConnectivityState,
                               isRankingAvailable: @escaping (PlayerStatLink) -> Bool,
                               localPageLimit: Int = OfflineSyncLimits.maxOfflinePage) -> (PlayerStatLink?) -> TileLinkState {
        { link in
            guard let link else { return .none }
            if connectivity != .offline { return .enabled(link) }
            switch link.offlineKind {
            case .scoreNavigation:
                return tier == .selectedSynced ? .enabled(link) : .gated(link, .scoresOnlineOnly)
            case let .ranking(page):
                if page > localPageLimit { return .gated(link, .rankingsBeyondTopN(limit: OfflineSyncLimits.topN)) }
                return isRankingAvailable(link) ? .enabled(link) : .gated(link, .rankingsNotSynced)
            }
        }
    }

    /// Unknown accounts are not materialized by a Settings CTA or an offline row tap.
    public static func allowsProfile(presence: OfflineEntityPresence, connectivity: SyncConnectivityState) -> Bool {
        connectivity != .offline || presence != .absent
    }
}
