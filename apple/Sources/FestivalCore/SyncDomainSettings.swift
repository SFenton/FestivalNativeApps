import Foundation

/// The stored scope of the top-song leaderboard domain.
public enum OfflineSyncSettingScope: Sendable {
    public static let selectedInstrumentsOnly = SyncDomainSettings.selectedInstrumentsOnly
}

public typealias OfflineSyncSettings = SyncDomainSettings
public typealias OfflineSyncDomain = SyncDomainID

/// The pending focus requested by an offline status CTA.
public struct SyncSettingsFocusRequest: Equatable, Sendable {
    public static let storageKey = "fst.settings.sync.focus"
    public let setting: SyncDomainSettings
    public var domain: SyncDomainID { setting.domain ?? .topSongLeaderboards }

    public init(setting: SyncDomainSettings) { self.setting = setting }

    public init(domain: SyncDomainID) {
        self.setting = SyncDomainSettings.setting(for: domain) ?? .albumArt
    }

    public init?(storedValue: String) {
        if let setting = SyncDomainSettings(rawValue: storedValue) {
            self.init(setting: setting)
        } else if let domain = SyncDomainID(rawValue: storedValue) {
            self.init(domain: domain)
        } else {
            return nil
        }
    }

    public var storedValue: String { setting.rawValue }
    public var identifier: String { setting.identifier }
}
